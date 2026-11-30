// SPDX-License-Identifier: GPL-3.0-or-later

mod archive;
mod discovery;
mod prefixes;
mod releases;
mod storage;

pub(crate) use discovery::{path_program, proton_root, wine_program};
pub(crate) use storage::{managed_prefix_root, prepare_managed_prefix};

use crate::{catalog::Catalog, runtime::Paths};
use anyhow::{Context, Result, bail, ensure};
use serde::Serialize;
use serde_json::{Value, json};
use std::{
    collections::{HashMap, VecDeque},
    fs, future,
    io::ErrorKind,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};
use storage::{Stage, clean_path, owner_tag, rename_new, runner_root};
use tokio::sync::watch;

const JOB_HISTORY: usize = 20;

pub struct Manager {
    paths: Paths,
    catalog: Arc<Catalog>,
    changes: watch::Sender<u64>,
    queue: Mutex<Queue>,
    utilities: Mutex<HashMap<i64, String>>,
}

#[derive(Default)]
struct Queue {
    next_id: u64,
    jobs: VecDeque<Job>,
}

#[derive(Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
enum State {
    Downloading,
    Verifying,
    Extracting,
    Installing,
    Complete,
    Cancelled,
    Error,
}

impl State {
    fn busy(self) -> bool {
        !matches!(self, Self::Complete | Self::Cancelled | Self::Error)
    }
}

#[derive(Serialize)]
struct Job {
    id: u64,
    tag: String,
    state: State,
    done: u64,
    total: u64,
    detail: String,
    #[serde(skip)]
    stop: watch::Sender<bool>,
}

impl Manager {
    pub fn new(paths: Paths, catalog: Arc<Catalog>) -> Self {
        Self {
            paths,
            catalog,
            changes: watch::channel(0).0,
            queue: Mutex::new(Queue::default()),
            utilities: Mutex::new(HashMap::new()),
        }
    }

    pub fn subscribe(&self) -> watch::Receiver<u64> {
        self.changes.subscribe()
    }

    pub fn busy(&self) -> bool {
        self.queue
            .lock()
            .expect("runner jobs lock")
            .jobs
            .iter()
            .any(|job| job.state.busy())
            || !self
                .utilities
                .lock()
                .expect("prefix utility lock")
                .is_empty()
    }

    pub fn jobs(&self) -> Value {
        let queue = self.queue.lock().expect("runner jobs lock");
        json!(queue.jobs)
    }

    pub async fn dispatch(self: &Arc<Self>, method: &str, params: &Value) -> Result<Value> {
        match method {
            "runners.list" => discovery::list(&self.paths, &self.catalog).await,
            "runners.releases" => releases::list(&self.paths).await,
            "runners.download" => self.download(
                params["tag"]
                    .as_str()
                    .context("Choose a GE-Proton release")?,
            ),
            "runners.cancel" => {
                self.cancel(params["id"].as_u64().context("Invalid download job ID")?)
            }
            "runners.remove" => {
                let path = PathBuf::from(params["id"].as_str().context("Invalid runner ID")?);
                let manager = Arc::clone(self);
                tokio::task::spawn_blocking(move || manager.remove_runner(&path))
                    .await
                    .context("Runner removal did not finish")?
            }
            "prefix.create" => self.create_prefix(params).await,
            "prefix.delete" => {
                let id = prefix_id(params)?;
                let manager = Arc::clone(self);
                tokio::task::spawn_blocking(move || manager.delete_prefix(id))
                    .await
                    .context("Prefix removal did not finish")?
            }
            "prefix.configure" => self.configure_prefix(prefix_id(params)?, params).await,
            _ => bail!("Unknown runner or prefix operation"),
        }
    }

    fn changed(&self) {
        self.changes.send_modify(|v| *v = v.wrapping_add(1));
    }

    fn update_job(&self, id: u64, update: impl FnOnce(&mut Job)) {
        let mut queue = self.queue.lock().expect("runner jobs lock");
        if let Some(job) = queue.jobs.iter_mut().find(|job| job.id == id) {
            update(job);
            drop(queue);
            self.changed();
        }
    }

    fn download(self: &Arc<Self>, tag: &str) -> Result<Value> {
        ensure!(releases::valid_tag(tag), "Invalid GE-Proton release tag");
        let mut queue = self.queue.lock().expect("runner jobs lock");
        ensure!(
            !queue.jobs.iter().any(|job| job.state.busy()),
            "Wait for the current GE-Proton download or cancel it first"
        );
        let root = runner_root(&self.paths, true)?;
        let destination = root.join(tag);
        match fs::symlink_metadata(&destination) {
            Ok(_) => bail!("A directory or file already occupies this release's destination"),
            Err(e) if e.kind() == ErrorKind::NotFound => {}
            Err(e) => return Err(e).context("Cannot inspect the GE-Proton destination"),
        }
        let stage = Stage::new(&root)?;
        let (stop, receiver) = watch::channel(false);
        queue.next_id += 1;
        let id = queue.next_id;
        let job = Job {
            id,
            tag: tag.to_owned(),
            state: State::Downloading,
            done: 0,
            total: 0,
            detail: String::new(),
            stop,
        };
        let row = json!(&job);
        if queue.jobs.len() == JOB_HISTORY {
            queue.jobs.pop_back();
        }
        queue.jobs.push_front(job);
        drop(queue);
        self.changed();
        let manager = Arc::clone(self);
        let tag = tag.to_owned();
        tokio::spawn(async move {
            let result = manager
                .run_download(id, tag, stage, destination, receiver)
                .await;
            manager.update_job(id, |job| match result {
                Ok(()) => {
                    job.state = State::Complete;
                    job.detail.clear();
                }
                Err(_) if *job.stop.borrow() => {
                    job.state = State::Cancelled;
                    job.detail.clear();
                }
                Err(error) => {
                    job.state = State::Error;
                    job.detail = error
                        .to_string()
                        .chars()
                        .filter(|c| !c.is_control())
                        .take(240)
                        .collect();
                }
            });
        });
        Ok(row)
    }

    fn cancel(&self, id: u64) -> Result<Value> {
        let mut queue = self.queue.lock().expect("runner jobs lock");
        let job = queue
            .jobs
            .iter_mut()
            .find(|job| job.id == id)
            .context("Download job not found")?;
        ensure!(
            job.state.busy() && job.state != State::Installing,
            "This download can no longer be cancelled"
        );
        job.stop.send_replace(true);
        job.detail = "Cancelling download".to_owned();
        let row = json!(job);
        drop(queue);
        self.changed();
        Ok(row)
    }

    async fn run_download(
        self: &Arc<Self>,
        id: u64,
        tag: String,
        stage: Stage,
        destination: PathBuf,
        mut stop: watch::Receiver<bool>,
    ) -> Result<()> {
        let download = cancellable(&mut stop, releases::Download::resolve(&tag)).await?;
        self.update_job(id, |job| job.total = download.total());
        let archive = stage.path().join("archive.tar.gz");
        let mut last_update = Instant::now();
        let verified = cancellable(
            &mut stop,
            download.transfer(&tag, &archive, |done| {
                if last_update.elapsed() >= Duration::from_millis(125) || done == download.total() {
                    last_update = Instant::now();
                    self.update_job(id, |job| job.done = done);
                }
            }),
        )
        .await?;
        self.update_job(id, |job| job.state = State::Verifying);
        ensure!(
            verified,
            "GE-Proton checksum did not match; the download was discarded"
        );
        let other_root = download.archive_root().to_owned();
        self.update_job(id, |job| job.state = State::Extracting);
        let manager = Arc::clone(self);
        tokio::task::spawn_blocking(move || {
            let unpacked =
                archive::unpack(&archive, stage.path(), &tag, &other_root, || *stop.borrow())?;
            ensure!(
                proton_root(&unpacked),
                "GE-Proton archive does not contain an executable Proton launcher"
            );
            storage::mark_runner(&unpacked, &tag)
                .context("Cannot mark the installed runner as managed")?;
            manager.begin_install(id)?;
            rename_new(&unpacked, &destination)
                .context("Cannot install GE-Proton without replacing the existing destination")?;
            Ok(())
        })
        .await
        .context("GE-Proton extraction did not finish")?
    }

    fn begin_install(&self, id: u64) -> Result<()> {
        let mut queue = self.queue.lock().expect("runner jobs lock");
        let job = queue
            .jobs
            .iter_mut()
            .find(|job| job.id == id)
            .context("Download job not found")?;
        ensure!(!*job.stop.borrow(), "Download cancelled");
        job.state = State::Installing;
        drop(queue);
        self.changed();
        Ok(())
    }

    fn remove_runner(&self, path: &Path) -> Result<Value> {
        ensure!(clean_path(path), "Invalid runner ID");
        let root = runner_root(&self.paths, false)?;
        ensure!(
            path.parent() == Some(root.as_path())
                && path
                    .file_name()
                    .and_then(|name| name.to_str())
                    .is_some_and(releases::valid_tag)
                && owner_tag(path).is_some(),
            "Only GE-Proton runners installed by X Games can be removed"
        );
        let key = path.to_str().context("Invalid runner ID")?;
        ensure!(
            !self
                .utilities
                .lock()
                .expect("prefix utility lock")
                .values()
                .any(|runner| {
                    runner == key || Path::new(runner).canonicalize().as_deref().ok() == Some(path)
                }),
            "A Wine configuration utility is using this runner"
        );
        storage::ensure_no_mounts(path)?;
        let stage = Stage::new(&root)?;
        self.catalog.with_unused_runner(key, || {
            rename_new(path, &stage.path().join("removed"))
                .context("Cannot move the managed GE-Proton runner into private storage")
        })?;
        self.changed();
        stage.remove()?;
        Ok(json!({ "removed": true }))
    }
}

fn prefix_id(params: &Value) -> Result<i64> {
    params["id"]
        .as_i64()
        .filter(|id| *id > 0)
        .context("Invalid prefix ID")
}

async fn cancellable<T>(
    stop: &mut watch::Receiver<bool>,
    operation: impl future::Future<Output = Result<T>>,
) -> Result<T> {
    ensure!(!*stop.borrow(), "Download cancelled");
    tokio::select! {
        biased;
        _ = stop.changed() => bail!("Download cancelled"),
        result = operation => result,
    }
}
