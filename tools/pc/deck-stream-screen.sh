#!/bin/bash
# Streams live Gamescope PipeWire output as hardware-encoded VAAPI H.264 on stdout.
set -euo pipefail
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

NODE=$(pw-dump | python3 -c "
import sys, json
d = json.load(sys.stdin)
for n in d:
    if n.get('type') == 'PipeWire:Interface:Node' and 'gamescope' in str(n.get('info', {}).get('props', {}).get('node.name', '')):
        print(n['id'])
        break
")
if [ -z "$NODE" ]; then
  echo "Error: Gamescope PipeWire node not found (is Gaming Mode active?)." >&2
  exit 1
fi

exec gst-launch-1.0 -q \
  pipewiresrc path="$NODE" do-timestamp=true ! \
  videoconvert ! video/x-raw,format=NV12 ! \
  vaapih264enc bitrate=6000 keyframe-period=30 rate-control=cbr tune=low-power ! \
  video/x-h264,stream-format=byte-stream,alignment=au ! \
  fdsink fd=1
