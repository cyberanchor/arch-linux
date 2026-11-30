#!/bin/bash
# Group 13: desktop / GUI inside the XFCE session of user "tester" (DISPLAY=:0).
# Prints "@@SHOT <name>@@" markers; the host driver (fcx.py run) answers each with a QEMU screendump.
. "$(dirname "$0")/lib.sh"
echo "== g13 gui"
TU=tester; TH=/home/tester
# Commands must run INSIDE the XFCE session (staff_u:staff_r:staff_t). "su tester" from the sysadm_t root shell keeps
# sysadm_t (wrong domain), so a small agent started by the session (XDG autostart) executes lines read from a FIFO.
mkdir -p $TH/.config/autostart; chown tester:tester $TH/.config $TH/.config/autostart
cat > $TH/fc-agent.sh <<'A'
#!/bin/bash
export DISPLAY=${DISPLAY:-:0}
F=/home/tester/fc-cmd
while true; do [ -p $F ] || { mkfifo $F 2>/dev/null; sleep 1; continue; }; if read -r line < $F; then eval "$line"; else sleep 0.2; fi; done 2>/dev/null
A
printf '[Desktop Entry]\nType=Application\nName=fc-agent\nExec=/usr/bin/bash /home/tester/fc-agent.sh\nX-GNOME-Autostart-enabled=true\n' > $TH/.config/autostart/fc-agent.desktop
chown tester:tester $TH/fc-agent.sh $TH/.config/autostart/fc-agent.desktop
if ! pgrep -u $TU -f fc-agent.sh >/dev/null; then echo "AGENT-NOT-RUNNING: log out and in again (autostart entry installed), then rerun this group"; fail agent-running "agent not started in the session"; fin; exit; fi
pass agent-running
RA(){ local o=$TH/fc-out d=$TH/fc-done; rm -f $o $d; ( printf '%s\n' "( $* ) > $o 2>&1; : > $d" > $TH/fc-cmd ) & local w=$!; for i in $(seq 80); do [ -e $d ] && break; sleep 0.5; done; kill $w 2>/dev/null; cat $o 2>/dev/null; [ -e $d ]; }
mr(){ local n=$1 x=$2; shift 2; local o; o=$(RA "$*" 2>&1); echo "$o" | grep -Eq -- "$x" && pass "$n" || fail "$n" "no match /$x/ in [$(echo "$o" | head -c 160 | tr "\n" "|")]"; }
shot(){ echo "@@SHOT $1@@"; sleep 3; }
pgrep -x Xorg >/dev/null && pass xorg-running || { fail xorg-running "no Xorg"; fin; exit; }
m xfce-session-procs 'xfwm4' sh -c 'ps -u tester -o comm= | sort -u | tr "\n" " "'
mr xrandr-display 'connected' 'xrandr 2>&1 | head -3'
shot desktop-initial
SK='logout|shutdown|reboot|poweroff|halt|suspend|hibernate|lock|screensaver-command|xfce4-session-settings.*--|dangerous'
cat > list.py <<'P'
import glob,re,sys,configparser
out=[]
for f in sorted(glob.glob("/usr/share/applications/*.desktop")):
    c=configparser.RawConfigParser(strict=False,interpolation=None)
    try: c.read(f,encoding="utf-8")
    except Exception: continue
    if "Desktop Entry" not in c: continue
    e=c["Desktop Entry"]
    if e.get("Type","Application")!="Application": continue
    ex=e.get("Exec","")
    ex=re.sub(r"%[a-zA-Z]","",ex).strip()
    if not ex: continue
    out.append((f.split("/")[-1][:-8],ex,e.get("Terminal","false"),e.get("NoDisplay","false")))
for n,ex,t,nd in out: print(f"{n}\t{ex}\t{t}\t{nd}")
P
python3 -I list.py > apps.tsv; echo "INFO desktop files: $(wc -l < apps.tsv)"
S0=$(date +%T)
[ -n "$FC_SKIPAPPS" ] && : > apps.tsv
while IFS=$'\t' read -r name ex term nodisp; do
  [ -n "$FC_FROM" ] && [[ "$name" < "$FC_FROM" || "$name" == "$FC_FROM" ]] && continue
  if echo "$name $ex" | grep -Eiq "$SK"; then skip "app-$name" "excluded (session control/lock): $ex"; continue; fi
  [ "$term" = true ] && ex="xfce4-terminal -e '$ex'"
  bin=$(echo "$ex" | awk '{print $1}'); bin=$(basename "$bin")
  case "$bin" in env) bin=$(echo "$ex" | awk '{for(i=2;i<=NF;i++) if ($i !~ /=/) {print $i; exit}}'); bin=$(basename $bin);; esac
  T0=$(date +%s)
  RA "(setsid nohup $ex >/dev/null 2>\&1 \&)" >/dev/null; sleep 5
  if pgrep -u $TU -f "$bin" >/dev/null 2>&1; then alive=1; else alive=0; fi
  shot "app-$name"
  pkill -u $TU -f "$bin" 2>/dev/null; sleep 1; pkill -9 -u $TU -f "$bin" 2>/dev/null
  CR=""; CR2=""
  if [ -n "$CR$CR2" ]; then fail "app-$name" "crash in journal: ${CR}${CR2}"; elif [ $alive = 1 ]; then pass "app-$name" ; else fail "app-$name" "process '$bin' not running after 5s (exec: $ex)"; fi
done < apps.tsv
[ -n "$FC_ONLY" ] && { fin; exit; }
echo "-- targeted functional checks"
echo "-- terminal"
RA "xfce4-terminal --disable-server -e 'sh -c \"echo term-ok > $TH/fc-term.out; sleep 2\"'" ; sleep 4; e terminal-ran term-ok cat $TH/fc-term.out
echo "-- Thunar file ops via thunar (open dir) + gio"
RA "mkdir -p $TH/fc-th && echo x > $TH/fc-th/a.txt"; RA "setsid thunar $TH/fc-th >/dev/null 2>&1 &"; sleep 5; shot thunar-dir
RA "gio copy $TH/fc-th/a.txt $TH/fc-th/b.txt && gio move $TH/fc-th/b.txt $TH/fc-th/c.txt && gio trash $TH/fc-th/a.txt; ls $TH/fc-th"| grep -q c.txt && pass gio-copy-move-trash || fail gio-copy-move-trash
pkill -u $TU thunar
echo "-- mousepad / ristretto"
RA "echo mousepad-text > $TH/fc-mp.txt; setsid mousepad $TH/fc-mp.txt >/dev/null 2>&1 &"; sleep 5; shot mousepad-file; pkill -u $TU mousepad
python3 -I - <<'P'
import zlib,struct
w,h=64,64
raw=b"".join(b"\x00"+bytes([(x*4)%256,(y*4)%256,128]*1)[0:1]+b"".join(bytes([(x*4)%256,(y*4)%256,128]) for x in range(w)) for y in range(h))
raw=b"".join(b"\x00"+b"".join(bytes([(x*4)%256,(y*4)%256,128]) for x in range(w)) for y in range(h))
def ch(t,d): c=struct.pack(">I",len(d))+t+d; return c+struct.pack(">I",zlib.crc32(t+d)&0xffffffff)
open("/home/tester/fc-test.png","wb").write(b"\x89PNG\r\n\x1a\n"+ch(b"IHDR",struct.pack(">IIBBBBB",w,h,8,2,0,0,0))+ch(b"IDAT",zlib.compress(raw))+ch(b"IEND",b""))
P
chown tester /home/tester/fc-test.png; chmod 644 /home/tester/fc-test.png
RA "setsid ristretto $TH/fc-test.png >/dev/null 2>&1 &"; sleep 6; shot ristretto-image; pgrep -u $TU ristretto >/dev/null && pass ristretto-image-open || fail ristretto-image-open "not running"; pkill -u $TU ristretto
echo "-- screenshooter / xfce4-settings / task manager"
RA "xfce4-screenshooter -f -s $TH/fc-shot.png" ; sleep 3; [ -s $TH/fc-shot.png ] && pass screenshooter-file "($(stat -c %s $TH/fc-shot.png) bytes)" || fail screenshooter-file "no file"
RA "setsid xfce4-settings-manager >/dev/null 2>&1 &"; sleep 5; shot settings-manager; pkill -u $TU xfce4-settings-manager
RA "setsid xfce4-taskmanager >/dev/null 2>&1 &"; sleep 5; shot taskmanager; pkill -u $TU xfce4-taskmanager
echo "-- clipboard / notify / keyboard / fonts"
have xclip && { RA "echo clip-ok | xclip -selection clipboard" >/dev/null; mr clipboard-roundtrip 'clip-ok' 'xclip -selection clipboard -o' ; } || skip clipboard "no xclip"
have xsel && skip xsel "xsel present" || echo "INFO xsel not installed"
have notify-send && { RA "notify-send fc-title fc-body"; sleep 1; shot notification; pass notify-send; } || skip notify-send absent
mr kbd-layouts 'layout' 'setxkbmap -query'
RA "setxkbmap -layout us,ru -option grp:alt_shift_toggle" && mr kbd-two-layouts 'us,ru' 'setxkbmap -query'
m fc-list-count '^[0-9]{2,}$' sh -c 'fc-list | wc -l'; m fc-match-sans '.' fc-match sans; m fc-match-mono '.' fc-match monospace
echo "-- audio stack"
mr pactl-info 'Server Name' 'pactl info 2>&1'
mr pactl-sinks '.' 'pactl list short sinks 2>&1'
RA "pactl load-module module-null-sink sink_name=fcnull >/dev/null 2>&1"; mr null-sink 'fcnull' 'pactl list short sinks'
python3 -I - <<'P'
import wave,math,struct
w=wave.open("/home/tester/fc-tone.wav","wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(44100)
w.writeframes(b"".join(struct.pack("<h",int(12000*math.sin(2*math.pi*440*i/44100))) for i in range(44100)))
w.close()
P
chown tester /home/tester/fc-tone.wav
have paplay && mr paplay-null-sink "." "paplay --device=fcnull $TH/fc-tone.wav && echo played" || skip paplay absent
have gst-launch-1.0 && { mr gst-audiotestsrc "." "gst-launch-1.0 -q audiotestsrc num-buffers=50 ! audioconvert ! wavenc ! filesink location=$TH/fc-gst.wav && echo ok"; [ -s $TH/fc-gst.wav ] && pass gst-wav-written || fail gst-wav-written; mr gst-playbin-fake "." "gst-launch-1.0 -q playbin uri=file://$TH/fc-gst.wav audio-sink=fakesink video-sink=fakesink && echo ok"; } || skip gst absent
have ffmpeg && skip ffmpeg-present present || skip ffmpeg "not installed (gstreamer used for media)"
RA "pactl unload-module module-null-sink" >/dev/null 2>&1
echo "-- LibreWolf wrapper"
ls /usr/bin/hardarch-browser >/dev/null 2>&1 && { echo '<html><body><h1 id=t>fc-local-page</h1></body></html>' > $TH/fc.html; chown tester $TH/fc.html; RA "setsid hardarch-browser file://$TH/fc.html >$TH/fc-browser.log 2>&1 &"; sleep 25; shot librewolf-local-page; head -5 $TH/fc-browser.log; pgrep -u $TU -fa 'librewolf|podman' | head -2; pkill -u $TU -f hardarch-browser; true; } || skip librewolf "no wrapper"
echo "-- screen locker"
if have light-locker-command; then RA "light-locker-command -l" >/dev/null; sleep 4; shot screen-locked; mr locker-query 'locked|active|[0-9a-z]' 'light-locker-command -q 2>&1 | head -2'; skip screen-unlock "unlock needs the password typed into the lock greeter (QEMU key events not reliable); session stays locked - log in again"; pgrep -u $TU -x xfwm4 >/dev/null && pass session-alive-while-locked || fail session-alive-while-locked "xfwm4 gone"
elif have xfce4-screensaver-command; then RA "xfce4-screensaver-command --lock"; sleep 3; shot screen-locked; RA "xfce4-screensaver-command --deactivate"; sleep 2; shot screen-unlocked
else skip screensaver "no locker"; fi
echo "-- journal crash scan of the whole GUI run"
m journal-no-segv-since-start 'NONE' sh -c "journalctl -S '$S0' --no-pager -o cat | grep -Ei 'segfault|SIGSEGV|SIGABRT|buffer overflow detected|stack smashing|general protection' | head -5 | grep . || echo NONE"
m dmesg-no-segv 'NONE' sh -c "dmesg | grep -Ei 'segfault|general protection|trap invalid' | tail -3 | grep . || echo NONE"
pkill -u $TU -f fc-agent.sh; rm -f $TH/fc-* $TH/.config/autostart/fc-agent.desktop; rm -rf $TH/fc-th
fin
