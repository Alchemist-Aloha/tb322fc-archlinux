#!/bin/bash
# Run on the tablet after the swap: AV1 (8/10-bit, hidden frames, resolution change), VP9 and H.264 against software, per frame.
D=$(mktemp -d); trap 'rm -rf $D' EXIT; cd "$D"; FF="ffmpeg -nostdin -y -v error"; fail=0
m() { $FF -f lavfi -i "$1" -t 4 -pix_fmt "$2" "${@:4}" "$3" 2>/dev/null; }
m mandelbrot=s=1280x720:r=30 yuv420p av1.mp4 -c:v libsvtav1 -preset 10 -b:v 2M -g 120
m mandelbrot=s=1920x1080:r=30 yuv420p10le av1_10.mp4 -c:v libsvtav1 -preset 10 -b:v 3M -g 120
m testsrc2=s=1920x1080:r=60 yuv420p av1_60.mp4 -c:v libsvtav1 -preset 10 -b:v 4M -g 60
m mandelbrot=s=1280x720:r=30 yuv420p vp9.webm -c:v libvpx-vp9 -b:v 2M -deadline good -cpu-used 5 -row-mt 1 -auto-alt-ref 1 -lag-in-frames 25
m mandelbrot=s=1280x720:r=30 yuv420p h264.mp4 -c:v libx264 -preset slow -bf 3
for f in av1.mp4 av1_10.mp4 av1_60.mp4 vp9.webm h264.mp4; do
  fmt=nv12; [[ $f == *_10* ]] && fmt=p010le
  $FF -i $f -pix_fmt $fmt -fps_mode passthrough -f framemd5 - | grep -v '^#' | awk '{print $NF}' > a
  IRIS_VAAPI_DEBUG=1 timeout 60 $FF -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi -i $f -vf hwdownload,format=$fmt -fps_mode passthrough -f framemd5 h 2> err
  grep -v '^#' h | awk '{print $NF}' > b; n=$(wc -l < a); s=$(paste a b | awk '$1==$2' | wc -l)
  echo "$f frames=$n hw=$(wc -l < b) same=$s grey=$(grep -c 'neutral gray' err)"; [[ $n -gt 0 && $n == "$s" ]] || { fail=1; grep -vE 'iris-vaapi: (submit|AV1|VP9|allocated|install)' err | tail -2; }
done; exit $fail
