#!/bin/sh
set -eu

cd "$(dirname "$0")"
mkdir -p media

make_clip() {
    id=$1
    seconds=$2
    picture=$3
    tone=$4

    ffmpeg -y -v error \
        -f lavfi -i "color=c=black:s=1280x720:r=25:d=$seconds,format=rgb24,geq=$picture,format=yuv420p" \
        -f lavfi -i "sine=frequency=$tone:sample_rate=44100:duration=$seconds" \
        -filter:a "volume=0.12" \
        -c:v libx264 -preset medium -crf 30 -pix_fmt yuv420p \
        -c:a aac -b:a 96k -ac 2 \
        -movflags +faststart -shortest \
        "media/$id.mp4"
}

make_clip dunes 12 "r='150+60*sin(Y/60+T*1.5)':g='110+40*sin(Y/90+T)':b='70+30*sin(X/200+T/2)'" 196
make_clip reef 15 "r='20+15*sin(X/50+T*2)':g='120+80*sin((X+Y)/70+T*3)':b='170+50*sin(Y/40-T*2)'" 262
make_clip harbour 10 "r='15+10*sin(T)':g='30+25*sin(Y/50+T)':b='80+70*sin(X/120-T*2)*cos(Y/80)'" 330
make_clip trail 18 "r='70+50*sin(X/90)':g='130+90*sin(Y/30+T*2)':b='40+20*sin(X/60+Y/60)'" 392
make_clip summit 8 "r='200+25*sin(X/15+Y/25+T)':g='205+25*sin(X/15+Y/25+T)':b='225+25*sin(X/15+Y/25+T)'" 440
make_clip night 20 "r='30+30*sin(T)':g='20+10*sin(X/100)':b='70+60*sin(X/100+Y/100-T)'" 147

ls -l media/*.mp4
