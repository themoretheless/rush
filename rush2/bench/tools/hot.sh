#!/bin/zsh
# hot.sh program pattern [least] : innermost loops whose code matches the pattern
python3 ${0:h}/loops.py $1 -m ${3:-5} | awk -v pat="$2" '/instructions/{if(k)print t; t=$0; k=0; next} NF==0{next} {t=t "\n" $0; if($0 ~ pat)k=1} END{if(k)print t}'
