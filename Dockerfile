FROM python:3.11-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends ffmpeg \
    && rm -rf /var/lib/apt/lists/*

# JavaScript runtime that yt-dlp needs for YouTube
COPY --from=denoland/deno:bin /deno /usr/local/bin/deno

# [default] includes yt-dlp-ejs, the scripts yt-dlp runs in Deno
RUN pip install --no-cache-dir -U "yt-dlp[default]" mutagen

COPY entrypoint.sh /usr/local/bin/dl-entrypoint
RUN chmod +x /usr/local/bin/dl-entrypoint

WORKDIR /downloads
ENTRYPOINT ["dl-entrypoint"]
