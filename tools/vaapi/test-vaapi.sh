#!/bin/bash
# Run on the tablet as the normal user. Compares VA-API decode to software, bit for bit, and tests encode.
export LIBVA_DRIVERS_PATH=$HOME/vaapi/libva-v4l2/build LIBVA_DRIVER_NAME=qcom
D=$(mktemp -d); trap 'rm -rf $D' EXIT; cd "$D"
FF="ffmpeg -nostdin -v error"; S="-f lavfi -i testsrc2=s=1920x1080:r=60 -t 5"
$FF $S -c:v libx264 -preset veryfast -pix_fmt yuv420p h264.mp4
$FF $S -c:v libx265 -preset ultrafast -x265-params log-level=error -pix_fmt yuv420p hevc.mp4
$FF $S -c:v libx265 -preset ultrafast -x265-params log-level=error -pix_fmt yuv420p10le hevc10.mp4
$FF $S -c:v libvpx-vp9 -deadline realtime -cpu-used 8 -row-mt 1 -pix_fmt yuv420p vp9.webm
fail=0
for f in h264.mp4 hevc.mp4 hevc10.mp4 vp9.webm; do
  fmt=nv12; [[ $f == hevc10* ]] && fmt=p010le
  sw=$($FF -i $f -pix_fmt $fmt -f md5 - 2>&1 | tail -1)
  s=$(date +%s.%N)
  hw=$(timeout 60 $FF -hwaccel vaapi -hwaccel_device /dev/dri/renderD128 -hwaccel_output_format vaapi -i $f -vf hwdownload,format=$fmt -f md5 - 2>&1 | tail -1)
  t=$(awk "BEGIN{printf \"%.1f\", $(date +%s.%N)-$s}")
  [[ $sw == MD5=* && $sw == "$hw" ]] && r=MATCH || { r="DIFF/FAIL: $hw"; fail=1; }
  echo "decode $f ${t}s: $r"
done
for c in h264 hevc; do
  timeout 60 $FF -vaapi_device /dev/dri/renderD128 $S -vf format=nv12,hwupload -c:v ${c}_vaapi -bf 0 -g 60 -rc_mode CBR -b:v 8M e_$c.mp4 2>&1 | tail -2
  n=$(ffprobe -v error -count_frames -select_streams v -show_entries stream=nb_read_frames -of csv=p=0 e_$c.mp4 2>/dev/null)
  ss=$($FF -nostats -v info -i e_$c.mp4 $S -lavfi '[0:v]setpts=N/60/TB[a];[1:v]format=yuv420p,setpts=N/60/TB[b];[a][b]ssim' -f null - 2>&1 | grep -o 'All:[0-9.]*')
  [[ $n == 300 ]] || fail=1
  echo "encode $c frames=$n ssim=$ss"
done
exit $fail
