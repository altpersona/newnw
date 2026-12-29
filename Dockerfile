# Headless newnw server image (M3.2). The build context is this repo; the
# vendored neverwinter.nim sources come in as a named build context so
# ../nwn/vendor lands at /src/nwn/vendor like in local builds:
#   docker compose build
#   # or:
#   docker build --build-context nwn-vendor=../nwn/vendor -t newnw-server .
FROM nimlang/nim:2.2.10 AS build
WORKDIR /tmp
RUN nimble install -y db_connector checksums
WORKDIR /src
COPY . /src/newnw
COPY --from=nwn-vendor . /src/nwn/vendor
WORKDIR /src/newnw
RUN nim c -d:release --hints:off --warnings:off -o:/out/newnw src/newnw.nim

FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends libsqlite3-0 ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 1000 --home /data --shell /usr/sbin/nologin newnw \
 && mkdir -p /data /usr/local/bin \
 && chown -R newnw:newnw /data
COPY --from=build /out/newnw /usr/local/bin/newnw
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh
USER newnw
ENV NWN_BIND=0.0.0.0 NWN_PORT=27000 \
    NWN_STATE_DB=/data/db/server-state.sqlite NWN_ROOT=/data/base \
    NWN_SPEED=1
VOLUME ["/data"]
EXPOSE 27000/udp
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
