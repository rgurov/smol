#!/bin/zsh
# Render icon.svg / icon-small.svg into AppIcon.appiconset and preview.png. Usage: build.sh <icon dir>
set -e
D=$1; T=$D/tools/tmp; S=$D/AppIcon.appiconset
rm -rf $T && mkdir -p $T $S
python3 -I $D/tools/gen.py $D
ql() { timeout 60 qlmanage -t -s $2 -o $T $1 >/dev/null 2>&1; mv $T/$(basename $1).png $3; }
render() { # svg size out. qlmanage (WebKit) draws filters but flattens onto white,
  # so render on white and on black and recover exact alpha: a = 1 - (W - B), color = B / a.
  sed 's#</defs>#</defs><rect width="1024" height="1024" fill="\#000"/>#' $1 > $T/black.svg
  ql $1 $2 $T/w.png; ql $T/black.svg $2 $T/b.png
  magick $T/w.png $T/b.png -fx "1-(u.g-v.g)" -colorspace gray $T/a.png
  magick $T/b.png $T/a.png -fx "v.r>0 ? min(1,u/v.r) : 0" $T/c.png
  magick $T/c.png $T/a.png -alpha off -compose CopyOpacity -composite PNG32:$3
}
for px in 16 32; do render $D/icon-small.svg $px $T/s$px.png; done
for px in 64 128 256 512 1024; do render $D/icon.svg $px $T/s$px.png; done
cp $T/s16.png  $S/icon_16x16.png
cp $T/s32.png  $S/icon_16x16@2x.png
cp $T/s32.png  $S/icon_32x32.png
cp $T/s64.png  $S/icon_32x32@2x.png
cp $T/s128.png $S/icon_128x128.png
cp $T/s256.png $S/icon_128x128@2x.png
cp $T/s256.png $S/icon_256x256.png
cp $T/s512.png $S/icon_256x256@2x.png
cp $T/s512.png $S/icon_512x512.png
cp $T/s1024.png $S/icon_512x512@2x.png
cat > $S/Contents.json <<'JSON'
{
  "images" : [
    { "filename" : "icon_16x16.png", "idiom" : "mac", "scale" : "1x", "size" : "16x16" },
    { "filename" : "icon_16x16@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "16x16" },
    { "filename" : "icon_32x32.png", "idiom" : "mac", "scale" : "1x", "size" : "32x32" },
    { "filename" : "icon_32x32@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "32x32" },
    { "filename" : "icon_128x128.png", "idiom" : "mac", "scale" : "1x", "size" : "128x128" },
    { "filename" : "icon_128x128@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "128x128" },
    { "filename" : "icon_256x256.png", "idiom" : "mac", "scale" : "1x", "size" : "256x256" },
    { "filename" : "icon_256x256@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "256x256" },
    { "filename" : "icon_512x512.png", "idiom" : "mac", "scale" : "1x", "size" : "512x512" },
    { "filename" : "icon_512x512@2x.png", "idiom" : "mac", "scale" : "2x", "size" : "512x512" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
# preview: 1024, 128, 32, 16 at true pixels, plus 32 and 16 magnified 8x (nearest) to inspect pixels, on light and dark rows
row() { # bg out
  magick -size 1900x1100 xc:$1 \
    $T/s1024.png -geometry +30+38 -composite \
    $T/s128.png -geometry +1090+486 -composite \
    $T/s32.png -geometry +1250+534 -composite \
    $T/s16.png -geometry +1310+542 -composite \
    \( $T/s32.png -filter point -resize 800% \) -geometry +1360+150 -composite \
    \( $T/s16.png -filter point -resize 800% \) -geometry +1360+600 -composite \
    $2
}
row '#F5F5F7' $T/light.png
row '#1E1E1E' $T/dark.png
magick $T/light.png $T/dark.png -append $D/preview.png
