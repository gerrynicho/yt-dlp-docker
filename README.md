# yt-dlp-docker

A short `dl` command that downloads videos and music with [yt-dlp](https://github.com/yt-dlp/yt-dlp). Everything runs in Docker, so you don't have to install Python, ffmpeg or yt-dlp yourself. Works on Windows and Linux.

```
dl https://www.youtube.com/watch?v=...
```

## Install

You need Docker with Compose: [Docker Desktop](https://www.docker.com/products/docker-desktop/) on Windows, or [Docker Engine](https://docs.docker.com/engine/install/) or Docker Desktop on Linux.

**Pick the location first: downloads are saved in the folder that contains this repo.** For example, make a `Videos/dl` folder and clone into that.

Then, from inside the repo:

**Windows**

```powershell
powershell -ExecutionPolicy Bypass -File add-path.ps1
```

This creates a `bin` folder next to the repo with the `dl` command in it, and adds it to your PATH. Open a new terminal afterwards.

**Linux**

```bash
bash add-path.sh
```

This links `~/.local/bin/dl` to the repo, and tells you if that folder still has to be added to your PATH.

The first download takes a few minutes longer, because it builds the Docker image.

## Use

| Command | What it does |
| --- | --- |
| `dl <url>` | Download a video, in the best quality up to 1080p |
| `dl <url> -a` | Audio only, as mp3 |
| `dl <url> -m` | Music: best audio, with metadata and cover image (also `--music`) |
| `dl <url> -b` | Download in the background (also `--background`) |
| `dl list` | Show ongoing downloads and their progress |
| `dl --version` | Show the dl and yt-dlp versions |
| `dl --help` | Show all options |

Put quotes around URLs that contain `&`.

Any other option goes straight to yt-dlp:

```
dl <url> --write-subs --limit-rate 2M
```

On Windows, use the long form of yt-dlp options (`--output`, not `-o`), because PowerShell claims some of the short ones for itself.

## Where files go

```
Videos/dl/
├── 2026-01-31/              single videos, by download date
│   └── Title [id].webm
├── Some playlist/           playlists, by name
│   └── 1 - Title [id].webm
└── yt-dlp-docker/           this repo
    └── logs/                logs of background downloads
```

## Update yt-dlp

Every download first checks for a newer yt-dlp, which takes a few seconds, and uses it if there is one. If the check fails, `dl` continues with the version in the Docker image.

That update isn't kept, so once `dl` says it is using a newer version, rebuild the image to avoid fetching it every time:

| Windows | Linux |
| --- | --- |
| `dl -Update` | `dl --update` |

## If something goes wrong

- **"HTTP Error 403":** `dl` already retries this up to 3 times. If it keeps happening, wait a while and try again.
- **"permission denied" from Docker on Linux:** your user may not use Docker yet. See [Docker's post-install steps](https://docs.docker.com/engine/install/linux-postinstall/).
- **`dl` stopped working after you moved or renamed the repo:** on Linux, run `add-path.sh` again. On Windows, delete `bin\dl.cmd` first, then run `add-path.ps1` again.

## Run the tests

The tests use a fake Docker and yt-dlp, so they need no network, download nothing and leave your PATH alone.

**Windows**

```powershell
powershell -ExecutionPolicy Bypass -File tests\dl.test.ps1
```

**Linux** (or WSL)

```bash
bash tests/dl.test.sh
bash tests/entrypoint.test.sh
```
