/* Private bridge for the trusted Code-Zero root updater. The caller verifies
 * the reviewed plan and owns the staging directory until this process exits.
 * stdout is reserved for the two transaction protocol markers. */
#define _POSIX_C_SOURCE 200809L

#include <alpm.h>
#include <signal.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

struct target {
    const char *archive; /* NULL for removal */
    const char *installed;
    const char *name;
    const char *version;
    const char *sha256;
    const char *guard;
    const char *reason;
    bool expect_absent;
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

static bool private_archive(const char *path)
{
    struct stat info;
    if (lstat(path, &info) < 0 || !S_ISREG(info.st_mode) || info.st_uid != 0 ||
        (info.st_mode & 022) != 0) {
        return false;
    }
    char *parent = strdup(path);
    if (!parent) {
        return false;
    }
    bool ok = true, immediate = true;
    for (char *slash; (slash = strrchr(parent, '/')) != parent; immediate = false) {
        *slash = '\0';
        if (lstat(parent, &info) < 0 || !S_ISDIR(info.st_mode) || info.st_uid != 0 ||
            (immediate ? (info.st_mode & 077) != 0 :
                         (info.st_mode & 022) != 0 && (info.st_mode & 01000) == 0)) {
            ok = false;
            break;
        }
        /* Reject components that could make lstat's ancestor checks misleading. */
        const char *base = base_name(parent);
        if (!*base || strcmp(base, ".") == 0 || strcmp(base, "..") == 0) {
            ok = false;
            break;
        }
    }
    free(parent);
    return ok && !immediate;
}

static bool verified_hash(const struct target *target)
{
    if (!private_archive(target->archive)) {
        fprintf(stderr, "%s: verified archives must be in root-private staging.\n", target->archive);
        return false;
    }
    char *sha256 = alpm_compute_sha256sum(target->archive);
    bool matches = sha256 && strcmp(sha256, target->sha256) == 0;
    free(sha256);
    if (!matches) {
        fprintf(stderr, "%s: verified archive checksum changed.\n", target->archive);
    }
    return matches;
}

static bool installed_matches(alpm_handle_t *handle, const struct target *target, const char *version)
{
    if (!target->guard) {
        return true;
    }
    if (!version) {
        return strcmp(target->guard, "-") == 0;
    }
    static const char *const files[] = {"desc", "files", "mtree", "install"};
    const char *db = alpm_option_get_dbpath(handle), *guard = target->guard;
    size_t size = strlen(db) + strlen(target->name) + strlen(version) + 32;
    char *path = malloc(size);
    if (!path) {
        return false;
    }
    bool ok = true;
    for (size_t i = 0; i < sizeof(files) / sizeof(*files) && ok; ++i) {
        snprintf(path, size, "%s/local/%s-%s/%s", db, target->name, version, files[i]);
        char *sum = alpm_compute_sha256sum(path);
        if (sum) {
            ok = consume(&guard, sum);
        } else {
            struct stat info;
            ok = lstat(path, &info) < 0 && errno == ENOENT && consume(&guard, "-");
        }
        free(sum);
        if (i + 1 < sizeof(files) / sizeof(*files)) {
            ok = ok && consume(&guard, ":");
        }
    }
    free(path);
    return ok && !*guard;
}

static alpm_pkg_t *load_archive(alpm_handle_t *handle, const struct target *target, bool scoped)
{
    alpm_pkg_t *pkg = NULL;
    if (alpm_pkg_load(handle, target->archive, 1, scoped ? 0 : ALPM_SIG_PACKAGE, &pkg) < 0) {
        report_error(handle, scoped ? "Cannot load verified archive"
                                    : "Cannot load archive with required trusted signature", target->archive);
        return NULL;
    }
    if (!archive_matches(target, pkg)) {
        fprintf(stderr, "%s: archive identity or basename does not match %s %s (archive contains %s %s).\n",
                target->archive, target->name, target->version, alpm_pkg_get_name(pkg), alpm_pkg_get_version(pkg));
        alpm_pkg_free(pkg);
        return NULL;
    }
    return pkg;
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
    if (!installed_matches(handle, target, version)) {
        fprintf(stderr, "%s: installed package identity changed; review a fresh plan.\n", target->name);
        return false;
    }
    if (target->expect_absent) {
        return true;
    }
    if (!target->archive) {
        if (alpm_remove_pkg(handle, installed) < 0) {
            report_error(handle, "Cannot stage removal of", target->name);
            return false;
        }
        return true;
    }

    if (target->sha256 && !verified_hash(target)) {
        return false;
    }
    alpm_pkg_t *pkg = load_archive(handle, target, target->sha256 != NULL);
    if (!pkg) {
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
        if (targets[i].expect_absent) {
            targets[i].seen = true;
        }
        if (!targets[i].seen) {
            fprintf(stderr, "ALPM dropped reviewed transaction target: %s.\n", targets[i].name);
            goto release_transaction;
        }
    }
    if (!alpm_trans_get_add(handle) && !alpm_trans_get_remove(handle)) {
        status = 0;
        goto release_transaction;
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
    for (size_t i = 0; i < count; ++i) {
        if (targets[i].reason) {
            alpm_pkg_t *pkg = alpm_db_get_pkg(local, targets[i].name);
            alpm_pkgreason_t reason = *targets[i].reason == '1' ? ALPM_PKG_REASON_DEPEND : ALPM_PKG_REASON_EXPLICIT;
            if (!pkg || (alpm_pkg_get_reason(pkg) != reason && alpm_pkg_set_reason(pkg, reason) < 0)) {
                report_error(handle, "Cannot restore installation reason for", targets[i].name);
                goto release_transaction;
            }
        }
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

static int check_archive(char **argv, const struct target *target)
{
    alpm_errno_t error;
    alpm_handle_t *handle = alpm_initialize(argv[1], argv[2], &error);
    if (!handle) {
        fprintf(stderr, "Cannot initialize ALPM: %s\n", alpm_strerror(error));
        return 1;
    }
    alpm_pkg_t *pkg = NULL;
    if (configure(handle, argv) && verified_hash(target)) {
        pkg = load_archive(handle, target, false);
    }
    bool valid = pkg != NULL;
    if (pkg) {
        alpm_pkg_free(pkg);
    }
    return alpm_release(handle) == 0 && valid ? 0 : 1;
}

static bool is_digest(const char *text)
{
    return strlen(text) == 64 && strspn(text, "0123456789abcdef") == 64;
}

static int usage(void)
{
    fputs("Usage: alpm-transaction ROOT DBPATH GPGDIR LOGFILE HOOKDIR ARCH\n"
          "    --add ARCHIVE EXPECTED_INSTALLED_OR_- EXPECTED_NAME EXPECTED_VERSION\n"
          "    | --verified-add ARCHIVE SHA256 EXPECTED_INSTALLED_OR_- EXPECTED_NAME EXPECTED_VERSION\n"
          "    | --remove NAME EXPECTED_INSTALLED  (repeat actions, each optionally followed by --guard IDENTITY)\n"
          "    | --expect-absent NAME (verify under the database lock, do not modify)\n"
          "    Additions can also specify --reason 0|1 after the action and optional guard.\n"
          "    Alternatively: --check-archive ARCHIVE SHA256 NAME VERSION\n", stderr);
    return 1;
}

int main(int argc, char **argv)
{
    if (geteuid() != 0) {
        fputs("alpm-transaction requires a trusted root caller.\n", stderr);
        return 1;
    }
    if (argc < 9 || (strcmp(argv[5], "-") != 0 && argv[5][0] != '/')) {
        return usage();
    }
    for (int i = 1; i <= 4; ++i) {
        if (argv[i][0] != '/') {
            return usage();
        }
    }
    const char *inherited = getenv("CODE_ZERO_UPDATE_LOCK_FD");
    if (inherited) {
        char *end;
        long fd = strtol(inherited, &end, 10);
        if (end == inherited || *end || fd < 3 || fd > 2147483647L ||
            fcntl((int)fd, F_SETFD, FD_CLOEXEC) < 0) {
            fputs("Cannot protect inherited Code-Zero transaction lock.\n", stderr);
            return 1;
        }
    }
    if (argc == 12 && strcmp(argv[7], "--check-archive") == 0 && argv[8][0] == '/' &&
        is_digest(argv[9]) && *argv[10] && *argv[11]) {
        const struct target archive = {
            .archive = argv[8], .sha256 = argv[9], .name = argv[10], .version = argv[11],
        };
        return check_archive(argv, &archive);
    }
    struct target *targets = calloc((size_t)(argc - 7) / 2, sizeof(*targets));
    if (!targets) {
        perror("Allocating ALPM transaction targets");
        return 1;
    }
    size_t count = 0;
    for (int i = 7; i < argc;) {
        bool scoped = strcmp(argv[i], "--verified-add") == 0;
        if ((scoped || strcmp(argv[i], "--add") == 0) && argc - i >= (scoped ? 6 : 5) &&
            argv[i + 1][0] == '/' && (!scoped || is_digest(argv[i + 2]))) {
            int offset = i + (scoped ? 3 : 2);
            if (!*argv[offset] || !*argv[offset + 1] || !*argv[offset + 2]) {
                free(targets);
                return usage();
            }
            targets[count++] = (struct target){
                .archive = argv[i + 1], .sha256 = scoped ? argv[i + 2] : NULL,
                .installed = argv[offset], .name = argv[offset + 1], .version = argv[offset + 2],
            };
            i = offset + 3;
        } else if (strcmp(argv[i], "--remove") == 0 && argc - i >= 3 &&
                   *argv[i + 1] && *argv[i + 2] && strcmp(argv[i + 2], "-") != 0) {
            targets[count++] = (struct target){ .name = argv[i + 1], .installed = argv[i + 2] };
            i += 3;
        } else if (strcmp(argv[i], "--expect-absent") == 0 && argc - i >= 2 && *argv[i + 1]) {
            targets[count++] = (struct target){ .name = argv[i + 1], .installed = "-", .expect_absent = true };
            i += 2;
        } else {
            free(targets);
            return usage();
        }
        if (argc - i >= 2 && strcmp(argv[i], "--guard") == 0 && *argv[i + 1]) {
            targets[count - 1].guard = argv[i + 1];
            i += 2;
        }
        if (targets[count - 1].archive && argc - i >= 2 && strcmp(argv[i], "--reason") == 0 &&
            (strcmp(argv[i + 1], "0") == 0 || strcmp(argv[i + 1], "1") == 0)) {
            targets[count - 1].reason = argv[i + 1];
            i += 2;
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
