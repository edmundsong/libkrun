#!/bin/sh
set -u
BUSYBOX=/bin/busybox

$BUSYBOX mkdir -p /proc /dev /sys /sysroot
$BUSYBOX mount -t devtmpfs devtmpfs /dev 2>/dev/null || true
$BUSYBOX mount -t proc proc /proc 2>/dev/null || true
$BUSYBOX mount -t sysfs sysfs /sys 2>/dev/null || true

echo "wait-init: started"
i=0
while [ "$i" -lt 50 ]; do
    if [ -b /dev/vda ]; then
        echo "wait-init: /dev/vda appeared after $((i * 100)) ms"
        if $BUSYBOX mount -t ext4 -o ro /dev/vda /sysroot; then
            echo "wait-init: root mount ok"
            /sysroot/bin/tdx-simple
            status=$?
            echo "wait-init: workload exit=exit status: $status"
        else
            echo "wait-init: root mount failed"
        fi
        while true; do $BUSYBOX sleep 1; done
    fi
    i=$((i + 1))
    $BUSYBOX sleep 0.1 2>/dev/null || $BUSYBOX sleep 1
done

echo "wait-init: /dev/vda absent after 5 seconds"
while true; do $BUSYBOX sleep 1; done
