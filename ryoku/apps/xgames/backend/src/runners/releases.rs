// SPDX-License-Identifier: GPL-3.0-or-later

use super::storage::{owner_tag, runner_root};
use crate::runtime::Paths;
use anyhow::{Context, Result, bail, ensure};
use reqwest::{Client, Response, StatusCode};
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256, Sha512};
use std::{path::Path, time::Duration};
use tokio::{fs::OpenOptions, io::AsyncWriteExt};

const RELEASE_API: &str = "https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases";
const ASSET_ROOT: &str = "https://github.com/GloriousEggroll/proton-ge-custom/releases/download";
const MAX_DOWNLOAD: u64 = 2 * 1024 * 1024 * 1024;
const MAX_METADATA: usize = 8 * 1024 * 1024;
const MAX_CHECKSUM: usize = 16 * 1024;

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    draft: bool,
    prerelease: bool,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    size: u64,
    digest: Option<String>,
}

enum Checksum {
    Sha256(String),
    Sha512(String),
}

enum Hasher {
    Sha256(Sha256),
    Sha512(Sha512),
}

pub(super) struct Download {
    client: Client,
    asset: Asset,
    expected: Checksum,
}

pub(super) fn valid_tag(tag: &str) -> bool {
    tag.len() <= 96
        && tag.strip_prefix("GE-Proton").is_some_and(|tail| {
            tail.as_bytes().first().is_some_and(u8::is_ascii_digit)
                && tail
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"-._".contains(&b))
        })
}

fn client() -> Result<Client> {
    Client::builder()
        .https_only(true)
        .user_agent("XGames/1 (+ryoku)")
        .connect_timeout(Duration::from_secs(15))
        .read_timeout(Duration::from_secs(45))
        .redirect(reqwest::redirect::Policy::limited(5))
        .build()
        .context("Cannot initialize HTTPS for GE-Proton")
}

async fn api(client: &Client, path: &str) -> Result<Response> {
    let response = client
        .get(format!("{RELEASE_API}{path}"))
        .header("Accept", "application/vnd.github+json")
        .header("X-GitHub-Api-Version", "2022-11-28")
        .timeout(Duration::from_secs(20))
        .send()
        .await
        .context("Could not reach the official GE-Proton release API")?;
    match response.status() {
        StatusCode::FORBIDDEN | StatusCode::TOO_MANY_REQUESTS => {
            bail!("GitHub denied or rate-limited the release request; try again later")
        }
        StatusCode::NOT_FOUND => bail!("GE-Proton release not found"),
        status if status.is_success() => Ok(response),
        _ => bail!("GitHub could not provide GE-Proton release metadata"),
    }
}

async fn asset(client: &Client, tag: &str, name: &str) -> Result<Response> {
    // Both components were selected from constrained names, not URLs supplied by a caller.
    let response = client
        .get(format!("{ASSET_ROOT}/{tag}/{name}"))
        .send()
        .await
        .context("Could not reach the official GE-Proton download")?;
    ensure!(
        response.status().is_success(),
        "GitHub could not provide the GE-Proton release asset"
    );
    Ok(response)
}

async fn limited(mut response: Response, limit: usize) -> Result<Vec<u8>> {
    ensure!(
        response.content_length().unwrap_or(0) <= limit as u64,
        "Release metadata exceeds its size limit"
    );
    let mut bytes = Vec::new();
    while let Some(chunk) = response
        .chunk()
        .await
        .context("Could not read GE-Proton release metadata")?
    {
        ensure!(
            chunk.len() <= limit - bytes.len(),
            "Release metadata exceeds its size limit"
        );
        bytes.extend_from_slice(&chunk);
    }
    Ok(bytes)
}

fn archive_assets(tag: &str) -> Vec<String> {
    match std::env::consts::ARCH {
        "x86_64" => vec![format!("{tag}-x86_64.tar.gz"), format!("{tag}.tar.gz")],
        "aarch64" => vec![format!("{tag}-aarch64.tar.gz")],
        _ => Vec::new(),
    }
}

impl Release {
    fn archive(&self) -> Option<&Asset> {
        if self.draft || self.prerelease || !valid_tag(&self.tag_name) {
            return None;
        }
        archive_assets(&self.tag_name).iter().find_map(|name| {
            self.assets
                .iter()
                .find(|asset| asset.name == *name && (1..=MAX_DOWNLOAD).contains(&asset.size))
        })
    }
}

pub(super) async fn list(paths: &Paths) -> Result<Value> {
    let releases: Vec<Release> = serde_json::from_slice(
        &limited(api(&client()?, "?per_page=30").await?, MAX_METADATA).await?,
    )
    .context("Invalid GE-Proton release metadata")?;
    let root = runner_root(paths, false)?;
    Ok(Value::Array(
        releases
            .into_iter()
            .filter(|release| release.archive().is_some())
            .map(|release| {
                let installed = owner_tag(&root.join(&release.tag_name)).is_some();
                json!({ "tag": release.tag_name, "installed": installed })
            })
            .collect(),
    ))
}

fn normalized_hex(value: &str, len: usize) -> Option<String> {
    (value.len() == len && value.bytes().all(|b| b.is_ascii_hexdigit()))
        .then(|| value.to_ascii_lowercase())
}

fn metadata_digest(asset: &Asset) -> Result<Option<Checksum>> {
    let Some(raw) = &asset.digest else {
        return Ok(None);
    };
    if let Some(hex) = raw.strip_prefix("sha256:") {
        let value =
            normalized_hex(hex, 64).context("GitHub supplied an invalid SHA-256 release digest")?;
        return Ok(Some(Checksum::Sha256(value)));
    }
    Ok(None)
}

fn named_checksum(text: &str, name: &str, len: usize) -> Result<String> {
    let mut expected = None;
    for line in text.lines() {
        let Some((hash, filename)) = line.trim().split_once(char::is_whitespace) else {
            continue;
        };
        let filename = filename.trim_start().trim_start_matches('*');
        if filename.strip_prefix("./").unwrap_or(filename) == name {
            ensure!(
                expected.is_none(),
                "GE-Proton checksum contains multiple values for the asset"
            );
            expected =
                Some(normalized_hex(hash, len).context("GE-Proton supplied an invalid checksum")?);
        }
    }
    expected.context("GE-Proton checksum does not name the selected archive")
}

impl Download {
    pub(super) async fn resolve(tag: &str) -> Result<Self> {
        let client = client()?;
        let response = api(&client, &format!("/tags/{tag}")).await?;
        let release: Release = serde_json::from_slice(&limited(response, MAX_METADATA).await?)
            .context("Invalid GE-Proton release metadata")?;
        ensure!(release.tag_name == tag, "Unexpected GE-Proton release tag");
        let selected = release
            .archive()
            .context("No compatible GE-Proton archive is available for this system")?;
        let expected = if let Some(digest) = metadata_digest(selected)? {
            digest
        } else {
            // Historical upstream releases may only publish a SHA-512 checksum file.
            let stem = selected
                .name
                .strip_suffix(".tar.gz")
                .context("Invalid GE-Proton archive name")?;
            let choices = [
                (format!("{stem}.sha256sum"), 64),
                (format!("{stem}.sha256"), 64),
                (format!("{stem}.sha512sum"), 128),
                (format!("{stem}.sha512"), 128),
            ];
            let (sidecar, len) = choices
                .iter()
                .find_map(|(name, len)| {
                    release
                        .assets
                        .iter()
                        .find(|asset| {
                            asset.name == *name && (1..=MAX_CHECKSUM as u64).contains(&asset.size)
                        })
                        .map(|asset| (asset, *len))
                })
                .context("GE-Proton did not publish a trusted checksum for this archive")?;
            let bytes = limited(asset(&client, tag, &sidecar.name).await?, MAX_CHECKSUM).await?;
            ensure!(
                bytes.len() as u64 == sidecar.size,
                "GE-Proton checksum file size does not match release metadata"
            );
            if let Some(Checksum::Sha256(digest)) = metadata_digest(sidecar)? {
                ensure!(
                    format!("{:x}", Sha256::digest(&bytes)) == digest,
                    "GE-Proton checksum file digest does not match GitHub metadata"
                );
            }
            let expected = named_checksum(
                std::str::from_utf8(&bytes).context("Invalid GE-Proton checksum file")?,
                &selected.name,
                len,
            )?;
            if len == 64 {
                Checksum::Sha256(expected)
            } else {
                Checksum::Sha512(expected)
            }
        };
        Ok(Self {
            client,
            asset: Asset {
                name: selected.name.clone(),
                size: selected.size,
                digest: None,
            },
            expected,
        })
    }

    pub(super) fn total(&self) -> u64 {
        self.asset.size
    }

    pub(super) fn archive_root(&self) -> &str {
        self.asset.name.trim_end_matches(".tar.gz")
    }

    pub(super) async fn transfer(
        &self,
        tag: &str,
        to: &Path,
        mut progress: impl FnMut(u64),
    ) -> Result<bool> {
        let mut response = asset(&self.client, tag, &self.asset.name).await?;
        ensure!(
            response
                .content_length()
                .is_none_or(|size| size == self.total()),
            "GE-Proton download size does not match release metadata"
        );
        let mut file = OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(to)
            .await
            .context("Cannot create the temporary GE-Proton archive")?;
        let mut hash = match self.expected {
            Checksum::Sha256(_) => Hasher::Sha256(Sha256::new()),
            Checksum::Sha512(_) => Hasher::Sha512(Sha512::new()),
        };
        let mut done = 0;
        while let Some(chunk) = response
            .chunk()
            .await
            .context("GE-Proton download was interrupted")?
        {
            done += chunk.len() as u64;
            ensure!(
                done <= self.total(),
                "GE-Proton download exceeds its declared size"
            );
            match &mut hash {
                Hasher::Sha256(h) => h.update(&chunk),
                Hasher::Sha512(h) => h.update(&chunk),
            }
            file.write_all(&chunk)
                .await
                .context("Cannot write the GE-Proton archive; check available space")?;
            progress(done);
        }
        ensure!(
            done == self.total(),
            "GE-Proton download ended before all bytes arrived"
        );
        file.flush()
            .await
            .context("Cannot finish writing the GE-Proton archive")?;
        Ok(match (hash, &self.expected) {
            (Hasher::Sha256(hash), Checksum::Sha256(digest)) => {
                format!("{:x}", hash.finalize()) == *digest
            }
            (Hasher::Sha512(hash), Checksum::Sha512(digest)) => {
                format!("{:x}", hash.finalize()) == *digest
            }
            _ => unreachable!(),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn checksum_must_match_the_exact_asset_name_and_be_unique() {
        let hex = "a".repeat(64);
        let name = "GE-Proton11-15-x86_64.tar.gz";
        let line = format!("{hex} *{name}\n");
        assert_eq!(named_checksum(&line, name, 64).unwrap(), hex);
        assert!(named_checksum(&line, "GE-Proton11-15-aarch64.tar.gz", 64).is_err());
        assert!(named_checksum(&line.repeat(2), name, 64).is_err());
        assert!(named_checksum(&format!("{hex}\n"), name, 64).is_err());
    }
}
