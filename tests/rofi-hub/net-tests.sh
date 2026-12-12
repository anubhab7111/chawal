#!/usr/bin/env bash
# rice-net: which saved profile does a click use? A profile's name is not its
# SSID ("Home 1"), and one pinned to a renamed interface can never activate.
# Stubs only (fake nmcli, rofi, notify-send, setsid first on PATH): no GUI, no radios.
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
NET=$ROOT/config-rice/.config/rice/bin/rice-net

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
LOG=$T/log

# uuid|name|interface|timestamp|ssid
cat >"$T/profiles" <<'EOF'
u-stale|Home|wlp0s20f3|900|Home
u-old|Home 2|wlan0|100|Home
u-good|Home 1|wlan0|500|Home
u-any|Cafe 1||50|Cafe
u-dead|Attic|wlp0s20f3|70|Attic
u-dopen|Lobby|wlp0s20f3|70|Lobby
u-colon|Colon|wlan0|70|a:b
EOF
cat >"$T/bin/nmcli" <<EOF
#!/usr/bin/env bash
echo "nmcli \$*" >>"$LOG"
case "\$*" in
"radio wifi") echo enabled ;;
"-t -f DEVICE,TYPE device") printf 'lo:loopback\nwlan0:wifi\np2p-dev-wlan0:wifi-p2p\n' ;;
"-t -f NAME connection show") cut -d'|' -f2 "$T/profiles"; echo lo ;;
"-t -f UUID,TYPE connection show")
    echo u-lo:loopback
    awk -F'|' '{ print \$1 ":802-11-wireless" }' "$T/profiles" ;;
*"802-11-wireless.ssid connection show "*)
    awk -F'|' 'NR > 1 { print "" }
        { print "connection.uuid:" \$1; print "connection.interface-name:" \$3
          print "connection.timestamp:" \$4; print "802-11-wireless.ssid:" \$5 }' "$T/profiles" ;;
"-t -f IN-USE,SIGNAL,SECURITY,SSID device wifi list --rescan no")
    printf '%s\n' ' :80:WPA2:Home' ' :70:WPA2:Attic' ' :60:WPA2:Cafe' ' :50::Lobby' ;;
"-t -f ACTIVE,SSID device wifi list --rescan no") echo "yes:\$(cat "$T/active")" ;;
"-t -f SSID,SECURITY device wifi list --rescan no")
    printf '%s\n' Home:WPA2 Attic:WPA2 Cafe:WPA2 Lobby: ;;
"connection up uuid u-stale" | "connection up id Home") exit 4 ;;
esac
EOF
for c in rofi notify-send setsid; do
    printf '#!/usr/bin/env bash\necho "%s $*" >>"%s"\n' "$c" "$LOG" >"$T/bin/$c"
done
chmod +x "$T"/bin/*

pass=0 fail=0
ok() { # NAME CMD...
    local name=$1
    shift
    if "$@"; then
        pass=$((pass + 1))
        echo "  ok    $name"
    else
        fail=$((fail + 1))
        echo "  FAIL  $name"
    fi
}
has() { grep -q -F -- "$1" "$LOG"; }
hasnt() { ! has "$1"; }
run() { # RETV ACTIVE_SSID [ROFI_INFO]
    : >"$LOG"
    echo "$2" >"$T/active"
    ROFI_INFO=${3:-} PATH="$T/bin:$PATH" ROFI_RETV=$1 bash "$NET" >"$T/out" 2>/dev/null
}
saved() { grep -a -F -- "$1" "$T/out" | grep -q -a $'\U000F0E1A'; }
unsaved() { ! saved "$1"; }

echo "connect"
run 1 Other Home
ok "newest profile that fits the interface"  has "nmcli connection up uuid u-good"
ok "the stale one is left alone"             hasnt "up uuid u-stale"
ok "no error shown"                          hasnt "notify-send"
run 1 Other Cafe
ok "a profile with no interface fits"        has "nmcli connection up uuid u-any"
run 1 Other a:b
ok "SSID with a colon"                       has "nmcli connection up uuid u-colon"
run 1 Other Attic
ok "only a stale profile: ask the password"  has "--ask Attic"
run 1 Other Lobby
ok "stale and open: plain connect"           has "nmcli device wifi connect Lobby"

echo "disconnect"
run 1 Home Home
ok "takes down the profile in use"           has "nmcli connection down uuid u-good"
ok "does not connect"                        hasnt "nmcli connection up"

echo "forget"
run 11 Other Home
ok "removes the working profile"             has "nmcli connection delete uuid u-good"
ok "and the stale one"                       has "nmcli connection delete uuid u-stale"
ok "and no other network"                    hasnt "delete uuid u-any"

echo "list"
run 0 Other
ok "Home is marked saved"                    saved Home
ok "Cafe is marked saved (named Cafe 1)"     saved Cafe
ok "Attic is not (it needs a password)"      unsaved Attic

echo
echo "passed: $pass   failed: $fail"
[ "$fail" -eq 0 ]
