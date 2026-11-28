/* Private bridge for the trusted Code-Zero root updater. The caller verifies
 * the reviewed plan and owns the staging directory until this process exits.
 * stdout is reserved for the two transaction protocol markers. */
#define _POSIX_C_SOURCE 200809L

#include <alpm.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

struct target {
    const char *archive; /* NULL for removal */
    const char *installed;
    const char *name;
    const char *version;
    bool seen;
};

static volatile sig_atomic_t cancelled;

static void cancel(int signo)
{
    (void)signo;
    cancelled = 1;
}

static bool install_signals(void)
{
    struct sigaction action = { .sa_handler = cancel, .sa_flags = SA_RESTART };
    sigemptyset(&action.sa_mask);
    if (sigaction(SIGINT, &action, NULL) < 0 || sigaction(SIGTERM, &action, NULL) < 0) {
        return false;
    }
    /* A closed protocol pipe must not kill the process holding db.lck. */
    action.sa_handler = SIG_IGN;
    return sigaction(SIGPIPE, &action, NULL) == 0;
}

static bool enter_commit(void)
{
    struct sigaction action = { .sa_handler = SIG_IGN };
    sigset_t signals, old_mask, pending;
    sigemptyset(&signals);
    sigemptyset(&action.sa_mask);
    sigaddset(&signals, SIGINT);
    sigaddset(&signals, SIGTERM);
    if (sigprocmask(SIG_BLOCK, &signals, &old_mask) < 0) {
        perror("Blocking cancellation signals");
        return false;
    }

    bool ready = false;
    if (sigpending(&pending) < 0) {
        perror("Checking cancellation signals");
    } else if (cancelled || sigismember(&pending, SIGINT) || sigismember(&pending, SIGTERM)) {
        cancelled = 1;
    } else if (sigaction(SIGINT, &action, NULL) < 0 || sigaction(SIGTERM, &action, NULL) < 0) {
        perror("Disabling cancellation during ALPM commit");
    } else {
        ready = true;
    }
    if (sigprocmask(SIG_SETMASK, &old_mask, NULL) < 0) {
        perror("Restoring signal mask");
        return false;
    }
    return ready;
}

static void log_message(void *ctx, alpm_loglevel_t level, const char *fmt, va_list args)
{
    (void)ctx;
    if (level & (ALPM_LOG_ERROR | ALPM_LOG_WARNING)) {
        fputs(level & ALPM_LOG_ERROR ? "ALPM error: " : "ALPM warning: ", stderr);
        vfprintf(stderr, fmt, args);
    }
}

static void report_event(void *ctx, alpm_event_t *event)
{
    (void)ctx;
    if (event->type == ALPM_EVENT_SCRIPTLET_INFO) {
        fputs(event->scriptlet_info.line, stderr);
    } else if (event->type == ALPM_EVENT_HOOK_RUN_START) {
        fprintf(stderr, "ALPM hook: %s\n", event->hook_run.name);
    }
}

static void decline_question(void *ctx, alpm_question_t *question)
{
    (void)ctx;
    /* No imported trust, dropped targets, or implied removals. There are no
     * sync databases from which an unreviewed provider could be selected. */
    question->any.answer = 0;
    if (question->type == ALPM_QUESTION_IMPORT_KEY) {
        fprintf(stderr, "Signing key %s is missing from the ALPM keyring; import is not permitted here.\n",
                question->import_key.fingerprint);
    }
}

static void report_error(alpm_handle_t *handle, const char *action, const char *subject)
{
    fprintf(stderr, "%s%s%s: %s\n", action, subject ? " " : "", subject ? subject : "",
            alpm_strerror(alpm_errno(handle)));
}

static void report_transaction_error(alpm_handle_t *handle, const char *action, alpm_list_t *data)
{
    const alpm_errno_t error = alpm_errno(handle);
    report_error(handle, action, NULL);
    for (alpm_list_t *item = data; item; item = item->next) {
        switch (error) {
        case ALPM_ERR_UNSATISFIED_DEPS: {
            alpm_depmissing_t *missing = item->data;
            char *dependency = alpm_dep_compute_string(missing->depend);
            fprintf(stderr, "%s requires %s", missing->target,
                    dependency ? dependency : missing->depend->name);
            if (missing->causingpkg) {
                fprintf(stderr, " (broken by changing %s)", missing->causingpkg);
            }
            fputc('\n', stderr);
            free(dependency);
            alpm_depmissing_free(missing);
            break;
        }
        case ALPM_ERR_CONFLICTING_DEPS: {
            alpm_conflict_t *conflict = item->data;
            char *reason = alpm_dep_compute_string(conflict->reason);
            fprintf(stderr, "%s conflicts with %s (%s)\n", alpm_pkg_get_name(conflict->package1),
                    alpm_pkg_get_name(conflict->package2), reason ? reason : conflict->reason->name);
            free(reason);
            alpm_conflict_free(conflict);
            break;
        }
        case ALPM_ERR_FILE_CONFLICTS: {
            alpm_fileconflict_t *conflict = item->data;
            fprintf(stderr, "%s: conflicting file %s", conflict->target, conflict->file);
            if (conflict->ctarget && *conflict->ctarget) {
                fprintf(stderr, " (also owned or targeted by %s)", conflict->ctarget);
            } else {
                fputs(" (already on the filesystem)", stderr);
            }
            fputc('\n', stderr);
            alpm_fileconflict_free(conflict);
            break;
        }
        case ALPM_ERR_PKG_INVALID_ARCH:
        case ALPM_ERR_PKG_INVALID:
        case ALPM_ERR_PKG_INVALID_CHECKSUM:
        case ALPM_ERR_PKG_INVALID_SIG:
            fprintf(stderr, "Rejected package: %s\n", (const char *)item->data);
            free(item->data);
            break;
        default:
            break;
        }
    }
    alpm_list_free(data);
}

static bool configure(alpm_handle_t *handle, char **argv)
{
    if (alpm_option_set_logcb(handle, log_message, NULL) < 0 ||
        alpm_option_set_eventcb(handle, report_event, NULL) < 0 ||
        alpm_option_set_questioncb(handle, decline_question, NULL) < 0) {
        report_error(handle, "Cannot configure ALPM callbacks", NULL);
        return false;
    }
    if (alpm_option_set_gpgdir(handle, argv[3]) < 0) {
        report_error(handle, "Cannot configure ALPM GPG directory", argv[3]);
        return false;
    }
    if (alpm_option_set_logfile(handle, argv[4]) < 0) {
        report_error(handle, "Cannot configure ALPM log", argv[4]);
        return false;
    }
    /* Retain libalpm's root-relative system hook directory; the site hook
     * directory is an absolute path and takes precedence by hook name. */
    if (strcmp(argv[5], "-") != 0 && alpm_option_add_hookdir(handle, argv[5]) < 0) {
        report_error(handle, "Cannot configure ALPM hook directory", argv[5]);
        return false;
    }
    if (alpm_option_set_default_siglevel(handle, ALPM_SIG_PACKAGE) < 0 ||
        alpm_option_set_local_file_siglevel(handle, ALPM_SIG_PACKAGE) < 0 ||
        alpm_option_set_checkspace(handle, 1) < 0) {
        report_error(handle, "Cannot configure ALPM signature or disk space checks", NULL);
        return false;
    }
    for (char *arch = argv[6], *next; arch; arch = next) {
        next = strchr(arch, ',');
        if (next) {
            *next++ = '\0';
        }
        if (!*arch || strcmp(arch, "auto") == 0 || strcmp(arch, "-") == 0) {
            fputs("ARCH must contain literal architecture names (comma-separated for multiple).\n", stderr);
            return false;
        }
        if (alpm_option_add_architecture(handle, arch) < 0) {
            report_error(handle, "Cannot configure ALPM architecture", arch);
            return false;
        }
    }
    return true;
}

static const char *base_name(const char *path)
{
    const char *slash = strrchr(path, '/');
    return slash ? slash + 1 : path;
}

static bool consume(const char **text, const char *part)
{
    size_t length = strlen(part);
    if (strncmp(*text, part, length) != 0) {
        return false;
    }
    *text += length;
    return true;
}

static bool archive_matches(const struct target *target, alpm_pkg_t *pkg)
{
    const char *file = alpm_pkg_get_filename(pkg);
    const char *version = alpm_pkg_get_version(pkg);
    const char *arch = alpm_pkg_get_arch(pkg);
    if (alpm_pkg_get_origin(pkg) != ALPM_PKG_FROM_FILE || !file || !version || !arch || !*arch ||
        strcmp(file, target->archive) != 0 || strcmp(version, target->version) != 0 ||
        strcmp(alpm_pkg_get_name(pkg), target->name) != 0) {
        return false;
    }

    /* makepkg omits the epoch from the basename, but not from .PKGINFO. */
    const char *epoch = strchr(version, ':');
    const char *base = base_name(file);
    return consume(&base, target->name) && consume(&base, "-") &&
           consume(&base, epoch ? epoch + 1 : version) && consume(&base, "-") &&
           consume(&base, arch) && consume(&base, ".pkg.tar") &&
           (!*base || (*base == '.' && base[1]));
}

static bool stage(alpm_handle_t *handle, alpm_db_t *local, const struct target *target)
{
    alpm_pkg_t *installed = alpm_db_get_pkg(local, target->name);
    const char *version = installed ? alpm_pkg_get_version(installed) : NULL;
    if ((!installed && alpm_errno(handle) != ALPM_ERR_PKG_NOT_FOUND) || (installed && !version)) {
        report_error(handle, "Cannot read installed package", target->name);
        return false;
    }
    if (strcmp(version ? version : "-", target->installed) != 0) {
        fprintf(stderr, "%s: installed version changed (reviewed %s, found %s); review a fresh plan.\n",
                target->name, target->installed, version ? version : "not installed");
        return false;
    }
    if (!target->archive) {
        if (alpm_remove_pkg(handle, installed) < 0) {
            report_error(handle, "Cannot stage removal of", target->name);
            return false;
        }
        return true;
    }

    alpm_pkg_t *pkg = NULL;
    if (alpm_pkg_load(handle, target->archive, 1, ALPM_SIG_PACKAGE, &pkg) < 0) {
        report_error(handle, "Cannot load archive with required trusted signature", target->archive);
        return false;
    }
    if (!archive_matches(target, pkg)) {
        fprintf(stderr, "%s: archive identity or basename does not match %s %s (archive contains %s %s).\n",
                target->archive, target->name, target->version, alpm_pkg_get_name(pkg), alpm_pkg_get_version(pkg));
        alpm_pkg_free(pkg);
        return false;
    }
    if (alpm_add_pkg(handle, pkg) < 0) {
        report_error(handle, "Cannot stage installation of", target->name);
        alpm_pkg_free(pkg);
        return false;
    }
    return true;
}

static int compare_targets(const void *left, const void *right)
{
    const struct target *a = left, *b = right;
    return strcmp(a->name, b->name);
}

static bool check_prepared(alpm_list_t *packages, struct target *targets, size_t count, bool adding)
{
    for (alpm_list_t *item = packages; item; item = item->next) {
        alpm_pkg_t *pkg = item->data;
        const struct target key = { .name = alpm_pkg_get_name(pkg) };
        struct target *target = bsearch(&key, targets, count, sizeof(*targets), compare_targets);
        if (!target || target->seen || (target->archive != NULL) != adding ||
            (adding ? !archive_matches(target, pkg) :
             strcmp(alpm_pkg_get_version(pkg), target->installed) != 0)) {
            fprintf(stderr, "ALPM prepared an unreviewed or duplicate %s: %s %s.\n",
                    adding ? "installation" : "removal", key.name, alpm_pkg_get_version(pkg));
            return false;
        }
        target->seen = true;
    }
    return true;
}

static int apply(char **argv, struct target *targets, size_t count)
{
    alpm_errno_t error;
    alpm_handle_t *handle = alpm_initialize(argv[1], argv[2], &error);
    if (!handle) {
        fprintf(stderr, "Cannot initialize ALPM (root %s, database %s): %s\n",
                argv[1], argv[2], alpm_strerror(error));
        return 1;
    }

    int status = 1;
    if (!configure(handle, argv) || cancelled) {
        goto release_handle;
    }
    if (alpm_trans_init(handle, 0) < 0) {
        report_error(handle, "Cannot begin ALPM transaction at", argv[2]);
        goto release_handle;
    }

    /* Populate installed state only under the same database lock as commit.
     * Check cache load separately: a name lookup can otherwise mask its error
     * with PKG_NOT_FOUND when considering a fresh installation. */
    alpm_db_t *local = alpm_get_localdb(handle);
    if (!local || (!alpm_db_get_pkgcache(local) && alpm_errno(handle) != ALPM_ERR_OK)) {
        report_error(handle, "Cannot read installed package database at", argv[2]);
        goto release_transaction;
    }
    for (size_t i = 0; i < count; ++i) {
        if (cancelled || !stage(handle, local, &targets[i])) {
            goto release_transaction;
        }
    }
    /* Stage in caller order, let ALPM perform its usual dependency ordering,
     * and check the resulting sets independently of either ordering. */
    qsort(targets, count, sizeof(*targets), compare_targets);
    for (size_t i = 1; i < count; ++i) {
        if (strcmp(targets[i - 1].name, targets[i].name) == 0) {
            fprintf(stderr, "Duplicate transaction target: %s.\n", targets[i].name);
            goto release_transaction;
        }
    }
    if (cancelled) {
        goto release_transaction;
    }
    alpm_list_t *data = NULL;
    if (alpm_trans_prepare(handle, &data) < 0) {
        report_transaction_error(handle, "ALPM preparation failed", data);
        goto release_transaction;
    }
    if (!check_prepared(alpm_trans_get_add(handle), targets, count, true) ||
        !check_prepared(alpm_trans_get_remove(handle), targets, count, false)) {
        goto release_transaction;
    }
    for (size_t i = 0; i < count; ++i) {
        if (!targets[i].seen) {
            fprintf(stderr, "ALPM dropped reviewed transaction target: %s.\n", targets[i].name);
            goto release_transaction;
        }
    }
    if (!enter_commit()) {
        goto release_transaction;
    }
    if (puts("transaction") == EOF || fflush(stdout) == EOF) {
        perror("Writing ALPM transaction marker");
        goto release_transaction;
    }
    data = NULL;
    status = 2;
    if (alpm_trans_commit(handle, &data) < 0) {
        report_transaction_error(handle, "ALPM commit failed", data);
        goto release_transaction;
    }
    status = 0;

release_transaction:
    if (alpm_trans_release(handle) < 0) {
        report_error(handle, "Cannot release ALPM transaction", NULL);
        status = status == 1 ? 1 : 2;
    }
release_handle:
    if (alpm_release(handle) < 0) {
        report_error(handle, "Cannot release ALPM handle", NULL);
        status = status == 1 ? 1 : 2;
    }
    if (status == 0 && (puts("done") == EOF || fflush(stdout) == EOF)) {
        perror("Writing ALPM completion marker after successful commit");
    }
    if (status == 1 && cancelled) {
        fputs("ALPM transaction cancelled before commit.\n", stderr);
    }
    return status;
}

static int usage(void)
{
    fputs("Usage: alpm-transaction ROOT DBPATH GPGDIR LOGFILE HOOKDIR ARCH\n"
          "    --add ARCHIVE EXPECTED_INSTALLED_OR_- EXPECTED_NAME EXPECTED_VERSION\n"
          "    | --remove NAME EXPECTED_INSTALLED  (repeat either action)\n", stderr);
    return 1;
}

int main(int argc, char **argv)
{
    if (geteuid() != 0) {
        fputs("alpm-transaction requires a trusted root caller.\n", stderr);
        return 1;
    }
    if (argc < 10 || (strcmp(argv[5], "-") != 0 && argv[5][0] != '/')) {
        return usage();
    }
    for (int i = 1; i <= 4; ++i) {
        if (argv[i][0] != '/') {
            return usage();
        }
    }
    struct target *targets = calloc((size_t)(argc - 7) / 3, sizeof(*targets));
    if (!targets) {
        perror("Allocating ALPM transaction targets");
        return 1;
    }
    size_t count = 0;
    for (int i = 7; i < argc;) {
        if (strcmp(argv[i], "--add") == 0 && argc - i >= 5 && argv[i + 1][0] == '/' &&
            *argv[i + 2] && *argv[i + 3] && *argv[i + 4]) {
            targets[count++] = (struct target){ argv[i + 1], argv[i + 2], argv[i + 3], argv[i + 4], false };
            i += 5;
        } else if (strcmp(argv[i], "--remove") == 0 && argc - i >= 3 &&
                   *argv[i + 1] && *argv[i + 2] && strcmp(argv[i + 2], "-") != 0) {
            targets[count++] = (struct target){ .name = argv[i + 1], .installed = argv[i + 2] };
            i += 3;
        } else {
            free(targets);
            return usage();
        }
    }
    if (!install_signals()) {
        perror("Installing ALPM signal handlers");
        free(targets);
        return 1;
    }
    const int status = apply(argv, targets, count);
    free(targets);
    return status;
}
