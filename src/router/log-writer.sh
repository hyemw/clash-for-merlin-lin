#!/bin/sh
# Runtime-only log, bounded to three files of 256 KiB. Close after each line.
# Replace the shell; awk blocks on input when idle (no polling or timer).
[ -n "$1" ] || exit 1
cd "$(dirname "$1")" || exit 1
LC_ALL=C exec awk -v limit=262144 '
BEGIN {while((getline line < "clash.log")>0) size+=length(line)+1; close("clash.log")}
{
    line=substr($0,1,limit-1)
    if(size+length(line)+1>limit) {
        close("clash.log")
        system("mv -f clash.log.1 clash.log.2 2>/dev/null")
        system("mv -f clash.log clash.log.1 2>/dev/null")
        size=0
    }
    print line >> "clash.log"
    close("clash.log")
    size+=length(line)+1
}'
