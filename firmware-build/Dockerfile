# Build environment for scripts/glinet-rmq1-build-firmware.sh. Nothing from the firmware is executed in here:
# the image is only unpacked, edited (text/bytes) and repacked.
FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates curl python3 squashfs-tools libarchive-tools cpio nodejs \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /work
ENTRYPOINT ["/repo/firmware-build/build.sh"]
