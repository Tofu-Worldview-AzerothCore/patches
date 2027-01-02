#!/bin/bash
# Tofu Worldview patcher for Mac (the Windows client running under CrossOver, Whisky, or Wine). "Tofu Worldview (Mac).command" runs it with --launch.
# Same job as tofu-patcher.ps1: reads the newest manifest.txt from this repo's latest GitHub release and makes this client match it, then shows the server status and the newest patch notes (tofu-launcher.ps1 shows them in a window on Windows), and starts WoW if it can.
# Written for the bash 3.2 that ships with macOS: no associative arrays, no ${x,,}.

set -u
MANIFEST_URL="${TOFU_MANIFEST_URL:-https://github.com/Tofu-Worldview-AzerothCore/patches/releases/latest/download/manifest.txt}"
NEWS_URL="${TOFU_NEWS_URL:-https://github.com/Tofu-Worldview-AzerothCore/patches/releases/download/news/}"
ME='tofu-patcher.sh'
# The public half of the key that signs manifest.txt. tofu-patcher.ps1 carries the same key as its RSA modulus.
SIGNING_KEY='-----BEGIN PUBLIC KEY-----
MIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAuLqabQjBmVMh7Q7Nsv0A
wPXiXjDVT1l+vwkZeH09zHgN5JOB0sBzm/f7opo8h1qmGNtZpF1c4fwRybN7rhTT
rT0heDhf+T21mb+MKNPLkKGGe2fssKJ2wwTo31wlTZntWFeI/JwQ/CInZJSZ46DU
X8VDIJ9434kw237NkyFQG4ZqbCiU3hR9jflK/HvW3ve4OkDbkOpPNXAEmBiscWOx
4LY1HIn4/8250DDf/QE7ROqH91qrs2vLP3t3CoP0JiugGXNMSU8ehXUydkyX3eWZ
X2d7iFvEUIdSa++V6H2gn+bmxoGi5LVX1/NW7tHkn5LNdhaBqmdQHzPZkOTSVvOd
C+bXVdxfe9d3NSgNNqBvpL8nrZUh4BiwRy59tuXrx6YCGYxcGiXIQJ9dgEsBnvXn
DIhRKVV3OMu6AiwU7cc0LG7iz5pCFsmNlHyZJpGnF4NmKR41DurJJm7Gmbg0D6LF
TqEYcDPoXzaUDhAMOhTPARplwopky2LZzWi+pHCRldczAgMBAAE=
-----END PUBLIC KEY-----'
BLIZZARD='patch.mpq patch-2.mpq patch-3.mpq'
TAB=$(printf '\t')

LAUNCH=0
[ "${1:-}" = "--launch" ] && LAUNCH=1
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
TOFU="$(dirname "$SELF")"
WOW="$(dirname "$TOFU")"
DATA="$WOW/Data"
TMP="$TOFU/downloads"
HASHES="$TOFU/hashes.txt"
ADDON_FOLDERS="$TOFU/addon-folders.txt"
ADDON_SHA="$TOFU/addon-pack.txt"
WARNINGS=0
CHANGED=0

say() { printf '%s\n' "$1"; }
warn() { printf '  WARNING: %s\n' "$1"; WARNINGS=$((WARNINGS + 1)); }
stop_with() { printf '\n%s\nIf this keeps happening, send Chris a screenshot of this window.\n' "$1"; exit 1; }
lower() { printf '%s' "$1" | tr 'A-Z' 'a-z'; }
in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

# ---- server status and patch notes ----
# Downloads a news file (written by tools/launcher_news.py on the host) and prints its text. Its last line, "sig<tab><base64>", signs every byte before it with the release key; an unsigned or changed file prints nothing. Exit code 2: the site did not answer.
news() { # name without .txt
  local f="$TMP/news-$1.txt" code
  code=$(curl -L --silent --connect-timeout 10 --max-time 30 -o "$f" -w '%{http_code}' "$NEWS_URL$1.txt") || return 2
  [ "$code" = 200 ] || return 1
  case "$(head -n 1 "$f")" in "tofu-$1 1"*) ;; *) return 1 ;; esac
  LC_ALL=C sed "/^sig$TAB/,\$d" "$f" > "$f.text"
  LC_ALL=C sed -n "s/^sig$TAB//p" "$f" | tr -d '\r\n' | openssl base64 -d -A > "$f.sig" 2>/dev/null
  printf '%s\n' "$SIGNING_KEY" > "$TMP/signing-key.pem"
  openssl dgst -sha256 -verify "$TMP/signing-key.pem" -signature "$f.sig" "$f.text" >/dev/null 2>&1 || return 1
  cat "$f.text"
}
port_open() { if [ "$(uname)" = Darwin ]; then nc -z -G 4 -w 4 "$1" "$2" >/dev/null 2>&1; else nc -z -w 4 "$1" "$2" >/dev/null 2>&1; fi; }
clock() { if [ "$(uname)" = Darwin ]; then date -r "$1" '+%I:%M %p'; else date -d "@$1" '+%I:%M %p'; fi | sed 's/^0//'; }
show_status() {
  local host text reached=1 line kind reason posted until rest back
  host=$(cat "$DATA"/*/realmlist.wtf 2>/dev/null | tr -d '\r"' | awk 'tolower($1) == "set" && tolower($2) == "realmlist" { print $3; exit }')
  [ -n "$host" ] || host=tofutemple.zapto.org
  say ''
  say 'SERVER'
  if port_open "$host" 3724 && port_open "$host" 8085; then say '  Online. Tofu Worldview is up. Have fun!'; return; fi
  text=$(news status); [ $? = 2 ] && reached=0
  line=$(printf '%s\n' "$text" | grep "^down$TAB" | tail -n 1)
  IFS="$TAB" read -r kind reason posted until rest <<EOF
$line
EOF
  case "$until" in ''|*[!0-9]*) until=0 ;; esac
  if [ "$until" -gt "$(date +%s)" ]; then
    back="It should be back by about $(clock "$until")."
    case "$reason" in
      update) say "  Updating, back soon. Chris is updating the server. $back No need to tell him." ;;
      restart) say "  Restarting, back soon. Chris is restarting the server. $back No need to tell him." ;;
      daily) say "  Daily restart, back soon. The server restarts once a day. $back" ;;
      *) say "  Down for maintenance. Chris is working on the server. $back No need to tell him." ;;
    esac
  elif [ "$reached" = 0 ]; then
    say '  No connection. Neither the server nor the update site answers. Check your internet connection.'
  else
    say '  Not answering. Nothing is planned, so it may have crashed. It often restarts by itself. If it is still down in 10 minutes, tell Chris.'
  fi
}
# The newest patch: its first lines here, and every patch in Tofu/patch-notes.txt.
show_notes() {
  local text
  text=$(news notes) || return 0
  printf '%s\n' "$text" | grep -v '^#' | sed '1d' > "$TOFU/patch-notes.txt"
  say ''
  awk '
    function flush_all(  i, n, t) {
      for (i = 1; i <= 4; i++) { t = tag[i]; n = count[t]; if (!n) continue
        printf "  %s (%d)\n", t, n
        for (j = 1; j <= n && j <= most[i]; j++) { print "    - " toupper(substr(note[t, j], 1, 1)) substr(note[t, j], 2); shown++ }
        total += n }
      if (total > shown) printf "  %d more notes are in Tofu/patch-notes.txt, and in the Journal in game.\n", total - shown
    }
    BEGIN { split("Added Changed Fixed Removed", tag, " "); split("4 3 3 2", most, " ") }
    /^- version:/ { if (seen++) exit; sub(/^- version: */, ""); sub(/^3\.3\.5 - /, ""); version = $0; next }
    /^ *date:/ && seen { sub(/^ *date: */, ""); date = $0; next }
    /^ *title:/ && seen { sub(/^ *title: */, ""); print "PATCH NOTES " version " (" date ")"; print $0; next }
    /^ *- / && seen { sub(/^ *- /, ""); t = $0; sub(/:.*/, "", t); sub(/^[A-Za-z]*: */, ""); note[t, ++count[t]] = $0 }
    END { flush_all() }
  ' "$TOFU/patch-notes.txt"
}

start_wow() {
  [ "$LAUNCH" = 1 ] || return 0
  show_status
  show_notes
  say ''
  [ "$WARNINGS" -gt 0 ] && say 'There were warnings above.'
  local wine=''
  for w in wine64 wine; do if command -v "$w" >/dev/null 2>&1; then wine="$w"; break; fi; done
  if [ -n "$wine" ]; then
    printf 'Press Return to start WoW, or close this window. '
    read -r _
    say 'Starting WoW...'
    (cd "$WOW" && nohup "$wine" Wow.exe >/dev/null 2>&1 &)
  else
    say 'Now start WoW the way you usually do (CrossOver, Whisky, or similar).'
  fi
}

# Hashes are cached by size and modified time, so large patches are not re-hashed on every launch.
touch "$HASHES" 2>/dev/null
sha256_of() {
  local f="$1" st line h
  if [ "$(uname)" = Darwin ]; then st=$(stat -f "%z$TAB%m" "$f"); else st=$(stat -c "%s$TAB%Y" "$f"); fi
  line=$(grep -F -- "$f$TAB$st$TAB" "$HASHES" | head -n 1)
  if [ -n "$line" ] && [ "$(printf '%s' "${line##*$TAB}" | wc -c)" -eq 64 ]; then printf '%s\n' "${line##*$TAB}"; return; fi
  h=$(shasum -a 256 "$f" | cut -d' ' -f1)
  grep -v -F -- "$f$TAB" "$HASHES" > "$HASHES.tmp"
  printf '%s\n' "$f$TAB$st$TAB$h" >> "$HASHES.tmp"
  mv "$HASHES.tmp" "$HASHES"
  printf '%s\n' "$h"
}

# Downloads a file, checks its SHA-256, and only then moves it into place.
install_file() { # name sha256 url dest
  local part="$TMP/$1.part" got
  rm -f "$part"
  curl -L --fail --retry 3 --show-error --progress-bar -o "$part" "$3" || { rm -f "$part"; return 1; }
  got=$(shasum -a 256 "$part" | cut -d' ' -f1)
  if [ "$got" != "$2" ]; then rm -f "$part"; say "  $1 did not match its checksum after downloading"; return 1; fi
  rm -f "$4"
  mv "$part" "$4"
}

# True when manifest.sig is a valid signature of the exact bytes of manifest.txt by the release key.
manifest_signed() {
  curl -L --fail --silent --retry 3 -o "$MF.sig" "${MANIFEST_URL%manifest.txt}manifest.sig" || return 1
  printf '%s\n' "$SIGNING_KEY" > "$TMP/signing-key.pem"
  openssl dgst -sha256 -verify "$TMP/signing-key.pem" -signature "$MF.sig" "$MF" >/dev/null 2>&1
}
# Leaves every file as it is and starts the installed version.
skip_update() {
  warn "$1 Nothing was changed. If you see this again tomorrow, send Chris a screenshot of this window."
  [ "$LAUNCH" = 1 ] || exit 1
  start_wow
  exit 0
}
older() { awk -v a="$1" -v b="$2" 'BEGIN { split(a, x, "."); split(b, y, "."); for (i = 1; i <= 4; i++) { if (x[i] + 0 < y[i] + 0) exit 0; if (x[i] + 0 > y[i] + 0) exit 1 } exit 1 }'; }

# CharSections.dbc with every hairstyle open at character creation comes twice: patch-e.mpq fits the game's own characters, and patch-hair-hd.mpq (which WoW does not read under that name) fits Patch-H's. A player may delete Patch-H, and its table without its textures breaks hair, so the second one is active, as patch-i.mpq, only beside Patch-H.
sync_hair_table() {
  local from="$DATA/patch-hair-hd.mpq" to="$DATA/patch-i.mpq" e hd=0
  for e in "$DATA"/*; do [ "$(lower "$(basename "$e")")" = patch-h.mpq ] && hd=1; done
  if [ "$hd" = 1 ] && [ -f "$from" ]; then
    if [ -f "$to" ] && [ "$(sha256_of "$to")" = "$(sha256_of "$from")" ]; then return; fi
    if cp "$from" "$to.part" && mv -f "$to.part" "$to"; then
      say '  added the hairstyles for the HD characters'
      CHANGED=1
    else
      warn 'Could not set the hairstyles for the HD characters. Some hair may look wrong.'
    fi
  elif [ -f "$to" ]; then
    rm -f "$to" && say '  removed the hairstyles for the HD characters (Patch-H is not installed)'
    CHANGED=1
  fi
}

# ---- checks ----
[ -f "$WOW/Wow.exe" ] || stop_with "Could not find Wow.exe in $WOW. Keep the Tofu folder and the Tofu Worldview launchers in your WoW folder, next to Wow.exe."
if pgrep -if '(^|[\\/ ])wow\.exe( |$)' >/dev/null 2>&1; then stop_with 'WoW is already running. Close the game, then start Tofu Worldview again.'; fi
mkdir -p "$TMP"
# Make the Mac launcher double-clickable from now on (zips made on Windows drop the executable bit).
for c in "$WOW"/Tofu\ Wo*.command; do
  [ -f "$c" ] || continue
  chmod +x "$c" 2>/dev/null
  xattr -d com.apple.quarantine "$c" 2>/dev/null
done

say 'Tofu Worldview: checking for updates...'
MF="$TMP/manifest.txt"
if ! curl -L --fail --silent --show-error --retry 3 -o "$MF" "$MANIFEST_URL" || ! grep -q '^version' "$MF"; then
  say '  Could not reach the update server.'
  sync_hair_table
  if [ "$LAUNCH" = 1 ]; then rm -rf "$WOW/Cache"; say '  Starting without updating.'; WARNINGS=0; start_wow; exit 0; fi
  exit 1
fi
# ---- signature: nothing in the manifest is used before it is verified ----
# A release published between the two downloads gives a mismatched pair, so the second try gets both again.
manifest_signed || { sleep 3; curl -L --fail --silent --retry 3 -o "$MF" "$MANIFEST_URL" && manifest_signed; } || skip_update 'The update could not be verified as coming from Tofu Worldview.'
tr -d '\r' < "$MF" | grep -v '^#' > "$MF.clean"

field() { grep "^$1$TAB" "$MF.clean" | head -n 1 | cut -f "$2"; }
VERSION=$(field version 2)
REALMLIST=$(field realmlist 2)
KEEP=$(lower "$(grep "^keep$TAB" "$MF.clean" | cut -f 2- | tr '\t' ' ')")
RETIRED=$(grep "^retired$TAB" "$MF.clean" | cut -f 2-)
STANDARD=$(grep "^standard$TAB" "$MF.clean" | cut -f 2- | tr '\t' ' ')

INSTALLED=$(head -n 1 "$TOFU/version.txt" 2>/dev/null | tr -d '\r ')
if [ -n "$INSTALLED" ] && older "$VERSION" "$INSTALLED"; then skip_update "The update server offered an older version ($VERSION) than the one installed ($INSTALLED)."; fi

# ---- the patcher scripts (this one restarts itself when it changes) ----
RESTART=0
# A script line keeps a SHA-1 in the third column for patchers from before SHA-256 and has its SHA-256 in the sixth.
while IFS="$TAB" read -r kind name sha1 size url sha rest <&3; do
  [ "$kind" = script ] || continue
  dest="$TOFU/$name"
  if [ -f "$dest" ] && [ "$(sha256_of "$dest")" = "$sha" ]; then continue; fi
  install_file "$name" "$sha" "$url" "$dest" || stop_with "Update failed while downloading $name. Check that you are online, then try again."
  say "  updated $name"
  [ "$name" = "$ME" ] && RESTART=1
done 3< "$MF.clean"
if [ "$RESTART" = 1 ] && [ -z "${TOFU_RESTARTED:-}" ]; then
  # The old file was replaced by a rename, so this running copy is untouched; hand over to the new one.
  TOFU_RESTARTED=1 exec bash "$TOFU/$ME" "$@"
fi
say "  newest version: $VERSION"

DATA_NAMES=$(lower "$(grep "^data$TAB" "$MF.clean" | cut -f 2 | tr '\n' ' ')")

# ---- move out every patch that is not Blizzard's, a kept HD patch, or a Tofu patch ----
shopt -s nullglob
for f in "$DATA"/[Pp][Aa][Tt][Cc][Hh]-*.[Mm][Pp][Qq]; do
  n=$(basename "$f")
  ln=$(lower "$n")
  if in_list "$ln" "$BLIZZARD patch-i.mpq $KEEP $DATA_NAMES"; then continue; fi
  mkdir -p "$DATA/Removed Patches"
  target="$DATA/Removed Patches/$n"
  [ -e "$target" ] && target="$DATA/Removed Patches/${n%.*}.$(date +%Y%m%d%H%M%S).${n##*.}"
  mv "$f" "$target" && say "  moved $n to Data/Removed Patches"
  CHANGED=1
done

# ---- HD patches every player needs: copy from Data/OPTIONAL PATCHES when missing ----
for p in $STANDARD; do
  [ -f "$DATA/$p" ] && continue
  if [ -f "$DATA/OPTIONAL PATCHES/$p" ]; then
    cp "$DATA/OPTIONAL PATCHES/$p" "$DATA/$p" && say "  added $p from OPTIONAL PATCHES"
    CHANGED=1
  else
    warn "$p is missing and is not in Data/OPTIONAL PATCHES. Ask Chris for it."
  fi
done

# ---- Tofu patches ----
while IFS="$TAB" read -r kind name sha size url rest <&3; do
  [ "$kind" = data ] || continue
  dest="$DATA/$name"
  # Find an existing copy whatever its letter case.
  for e in "$DATA"/*; do [ "$(lower "$(basename "$e")")" = "$(lower "$name")" ] && dest="$e"; done
  have=''
  [ -f "$dest" ] && have=$(sha256_of "$dest")
  [ "$have" = "$sha" ] && continue
  if [ "$url" = bundled ]; then warn "$name is missing or out of date, and it is too large to download here. Ask Chris for the current client."; continue; fi
  say "  downloading $name ($((size / 1048576)) MB)"
  # The old copy stays until the new one is checked and in place, so a failed download never leaves the client without it.
  install_file "$name" "$sha" "$url" "$DATA/$name" || stop_with "Update failed while downloading $name. Check that you are online, then try again."
  # A copy whose name differs only in letter case is another file on a case-sensitive disk.
  if [ "$dest" != "$DATA/$name" ] && [ -f "$dest" ] && ! [ "$dest" -ef "$DATA/$name" ]; then rm -f "$dest"; fi
  CHANGED=1
done 3< "$MF.clean"

# ---- HD hairstyle table: only with Patch-H ----
sync_hair_table

# ---- Tofu addon pack: replaces only the folders Tofu manages ----
ADDONS=$(grep "^addons$TAB" "$MF.clean" | head -n 1)
if [ -n "$ADDONS" ]; then
  IFS="$TAB" read -r kind name sha size url folders <<EOF
$ADDONS
EOF
  AD="$WOW/Interface/AddOns"
  havesha=$(head -n 1 "$ADDON_SHA" 2>/dev/null)
  missing=0
  OLDIFS=$IFS; IFS='|'
  for d in $folders; do [ -n "$d" ] && [ ! -d "$AD/$d" ] && missing=1; done
  IFS=$OLDIFS
  if [ "$havesha" != "$sha" ] || [ "$missing" = 1 ]; then
    say "  downloading addons ($((size / 1048576)) MB)"
    install_file "$name" "$sha" "$url" "$TMP/$name" || stop_with 'Update failed while downloading the addons. Check that you are online, then try again.'
    mkdir -p "$AD"
    { [ -f "$ADDON_FOLDERS" ] && cat "$ADDON_FOLDERS"; printf '%s\n' "$folders" | tr '|' '\n'; } | sort -u | while IFS= read -r d; do
      case "$d" in ''|Blizzard_*|*/*|*..*) continue ;; esac
      rm -rf "$AD/$d"
    done
    unzip -q -o "$TMP/$name" -d "$AD" || stop_with 'Could not unpack the addons.'
    rm -f "$TMP/$name"
    printf '%s\n' "$folders" | tr '|' '\n' > "$ADDON_FOLDERS"
    printf '%s\n' "$sha" > "$ADDON_SHA"
    say '  installed the Tofu addons'
    CHANGED=1
  fi
fi

# ---- addons renamed by Tofu ----
# Postal is now TofuMail, Sushi Sort is now TofuSort, and TofuSetup is now part of TofuUI (its variables keep their names): delete the old folders and move each old settings file to the new name, never overwriting a new one.
rename_addon() {
  local old="$1" new="$2" oldvar="$3" newvar="$4" f t
  case "|$folders|" in *"|$new|"*) ;; *) return 0 ;; esac
  rm -rf "$WOW/Interface/AddOns/$old" || warn "could not delete the old $old addon"
  [ -d "$WOW/WTF/Account" ] || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    t="${f%/*}/$new.lua"
    [ -e "$t" ] && continue
    if LC_ALL=C sed "s/^$oldvar = /$newvar = /" "$f" > "$t.part" && mv "$t.part" "$t"; then rm -f "$f"; else warn "could not move the $old settings to $new"; fi
  done <<EOF
$(find "$WOW/WTF/Account" -type f -path "*/SavedVariables/$old.lua")
EOF
}
if [ -n "$ADDONS" ]; then
  rename_addon Postal TofuMail Postal3DB TofuMailDB
  rename_addon SushiSort TofuSort SOCD TofuSortDB
  rename_addon TofuSetup TofuUI TofuSetupDB TofuSetupDB
fi

# ---- retired addons ----
# Addons on the manifest's retired line leave this client for good: their folder (also one an older launcher moved to Interface/Removed AddOns) and their settings files are deleted.
# Tofu UI takes over Jamba's guild bank gold amounts: Jamba-Trade's settings are added to Tofu UI's file, which reads them at the next login and does not save them again.
if [ -d "$WOW/WTF/Account" ] && [ -n "$ADDONS" ]; then
  case "$TAB$RETIRED$TAB" in *"${TAB}Jamba-Trade$TAB"*)
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      { printf '\n'; cat "$f"; } >> "${f%/*}/TofuUI.lua" && rm -f "$f" || warn 'could not take over the guild bank gold amounts from Jamba'
    done <<EOF
$(find "$WOW/WTF/Account" -type f -path "*/SavedVariables/Jamba-Trade.lua")
EOF
  ;; esac
fi
REMOVED="$WOW/Interface/Removed AddOns"
while IFS= read -r d; do
  case "$d" in ''|Blizzard_*|*/*|*\\*|*:*|*..*|*[*?[]*) continue ;; esac
  case "|${folders:-}|" in *"|$d|"*) continue ;; esac
  gone=0
  for t in "$WOW/Interface/AddOns/$d" "$REMOVED/$d" "$REMOVED/$d".[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]; do
    [ -d "$t" ] || continue
    if rm -rf "$t"; then gone=1; else warn "could not delete the retired addon $d"; fi
  done
  if [ -d "$WOW/WTF/Account" ]; then
    find "$WOW/WTF/Account" -type f \( -path "*/SavedVariables/$d.lua" -o -path "*/SavedVariables/$d.lua.bak" \) -exec rm -f {} + || warn "could not delete the settings of the retired addon $d"
  fi
  if [ "$gone" = 1 ]; then
    say "  deleted the retired addon $d"
    CHANGED=1
  fi
done <<EOF
$(printf '%s' "$RETIRED" | tr '\t' '\n')
EOF
rmdir "$REMOVED" 2>/dev/null

# ---- client ID ----
# Writes a small addon holding a hash of the machine ID and this folder, so patch notes show once per client rather than once per account.
if [ "$(uname)" = Darwin ]; then MACHINE=$(ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | awk -F'"' '/IOPlatformUUID/ { print $4 }'); else MACHINE=$(cat /etc/machine-id 2>/dev/null); fi
ID_DIR="$WOW/Interface/AddOns/TofuClientId"
CLIENT_ID=''
[ -n "$MACHINE" ] && CLIENT_ID=$(printf '%s|%s' "$MACHINE" "$WOW" | shasum -a 1 | cut -d' ' -f1)
if [ -z "$CLIENT_ID" ] || ! mkdir -p "$ID_DIR" || ! printf '%s\r\n' '## Interface: 30300' '## Title: Tofu Client ID' '## Notes: Lets patch notes show once per PC. Written by the Tofu launcher.' 'TofuClientId.lua' > "$ID_DIR/TofuClientId.toc" || ! printf 'TOFU_CLIENT_ID = "%s"\r\n' "$CLIENT_ID" > "$ID_DIR/TofuClientId.lua"; then
  say '  note: could not write the client ID, so patch notes may pop up once per account.'
fi

# ---- realmlist ----
if [ -n "$REALMLIST" ]; then
  want="set realmlist $REALMLIST"
  found=0
  for r in "$DATA"/*/realmlist.wtf; do
    found=1
    if [ "$(tr -d '\r' < "$r" | sed '/^[[:space:]]*$/d')" != "$want" ]; then
      printf '%s\r\n' "$want" > "$r"
      say "  set the realmlist to $REALMLIST"
    fi
  done
  [ "$found" = 1 ] || warn 'Could not find realmlist.wtf in any Data language folder.'
fi

# ---- Wow.exe name check ----
# The stock 3.3.5a client (build 12340) rejects digits, three letters in a row, and reserved names in character names (ValidateName); make that function return CHAR_NAME_SUCCESS so the server decides, as mod-two-names does.
EXE="$WOW/Wow.exe"
NAME_OFF=2818960
name_bytes() { od -An -tx1 -j "$NAME_OFF" -N 6 "$EXE" 2>/dev/null | tr -d ' \n'; }
case "$(name_bytes)" in
  b857000000c3) ;;
  558bec8b4508)
    if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\270\127\000\000\000\303' | dd of="$EXE" bs=1 seek="$NAME_OFF" conv=notrunc 2>/dev/null && [ "$(name_bytes)" = b857000000c3 ]; then
      say '  allowed numbers, repeated letters, and more in character names (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
      CHANGED=1
    else
      warn 'Could not update Wow.exe to allow numbers in character names. Everything else works.'
    fi
    ;;
  *) say '  note: this Wow.exe is not the standard 3.3.5a build, so its name check was left alone (character names may be limited to letters).' ;;
esac

# ---- Wow.exe raid level check ----
# The stock client will not convert a group to a raid below level 10 (Script_ConvertToRaid); lower its limit to 1 and let Group.Raid.LevelRestriction in worldserver.conf decide. The TofuRaidFix addon handles the matching UI button.
RAID_OFF=1523289
raid_bytes() { od -An -tx1 -j "$RAID_OFF" -N 9 "$EXE" 2>/dev/null | tr -d ' \n'; }
case "$(raid_bytes)" in
  83b9c0000000017c3e) ;;
  83b9c00000000a7c3e)
    if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\001' | dd of="$EXE" bs=1 seek=$((RAID_OFF + 6)) conv=notrunc 2>/dev/null && [ "$(raid_bytes)" = 83b9c0000000017c3e ]; then
      say '  allowed players below level 10 to convert a group to a raid (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
      CHANGED=1
    else
      warn 'Could not update Wow.exe to allow low-level raid groups. Everything else works.'
    fi
    ;;
  *) say '  note: this Wow.exe is not the standard 3.3.5a build, so its raid level check was left alone (raid groups may need level 10).' ;;
esac

# ---- Wow.exe memory limit (Large Address Aware) ----
# Set the Large Address Aware bit (0x0020) in the PE header's Characteristics field so the 32-bit client gets 4 GB of address space instead of 2 GB and stops running out of memory with HD models and addons.
LAA_OFF=294
laa_bytes() { [ "$(od -An -tx1 -j 60 -N 4 "$EXE" 2>/dev/null | tr -d ' \n')" = 10010000 ] && od -An -tx1 -j "$LAA_OFF" -N 2 "$EXE" 2>/dev/null | tr -d ' \n'; }
case "$(laa_bytes)" in
  2301) ;;
  0301)
    if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\043' | dd of="$EXE" bs=1 seek="$LAA_OFF" conv=notrunc 2>/dev/null && [ "$(laa_bytes)" = 2301 ]; then
      say '  let WoW use up to 4 GB of memory, so it runs out of memory less often (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
      CHANGED=1
    else
      warn 'Could not update Wow.exe to use more memory. Everything else works.'
    fi
    ;;
  *) say '  note: this Wow.exe is not the standard 3.3.5a build, so its memory limit was left alone (it may crash when it runs out of memory).' ;;
esac

# ---- Wow.exe inspecting enemy players ----
# The stock client will not inspect a player you can attack (CanInspect and NotifyInspect); remove the two jumps that give up. The server side is mod-forever-journal and the Journal addon adds Inspect to the menu.
INSPECT_A=1177695
INSPECT_B=1186730
inspect_bytes() { od -An -tx1 -j $((INSPECT_A - 2)) -N 6 "$EXE" 2>/dev/null | tr -d ' \n'; od -An -tx1 -j $((INSPECT_B - 2)) -N 6 "$EXE" 2>/dev/null | tr -d ' \n'; }
case "$(inspect_bytes)" in
  84c090908b1684c090908b17) ;;
  84c0754d8b1684c0754f8b17|84c090908b1684c0754f8b17|84c0754d8b1684c090908b17)
    if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\220\220' | dd of="$EXE" bs=1 seek="$INSPECT_A" conv=notrunc 2>/dev/null && printf '\220\220' | dd of="$EXE" bs=1 seek="$INSPECT_B" conv=notrunc 2>/dev/null && [ "$(inspect_bytes)" = 84c090908b1684c090908b17 ]; then
      say '  allowed inspecting enemy players (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
      CHANGED=1
    else
      warn 'Could not update Wow.exe to inspect enemy players. Everything else works.'
    fi
    ;;
  *) say '  note: this Wow.exe is not the standard 3.3.5a build, so its inspect check was left alone (enemy players cannot be inspected).' ;;
esac

# ---- Wow.exe tilting models ----
# A model frame only turns its model about the vertical axis. The end of the function that places it (0x95FC1C) now runs 76 bytes put in the zeros after the program code (0x9DE3B3): every whole turn in the frame's facing tilts the model by 0.01 radian towards the viewer. An ordinary facing holds no whole turn and shows as before. Used by the Journal's model viewer (ModelView.lua).
TILT_CODE=6150067
TILT_JUMP=5632028
TILT_ZERO="$(printf '%0152d' 0)"
TILT_NEW='8b8ea0020000d98628030000d9ebd8c0def9d9fcd80da8b29e00d9fb81c1b40000006a035ad901d94108d9c1d8cbd9c1d8cddec1d919d8cad9c9d8cbdee9d9590883c1104a75de0f775ec9c3'
tilt_bytes() { od -An -v -tx1 -j "$TILT_CODE" -N 76 "$EXE" 2>/dev/null | tr -d ' \n'; printf ' '; od -An -v -tx1 -j "$TILT_JUMP" -N 5 "$EXE" 2>/dev/null | tr -d ' \n'; }
case "$(tilt_bytes)" in
  "$TILT_NEW e992e70700") ;;
  "$TILT_ZERO 5e8be55dc3"|"$TILT_NEW 5e8be55dc3")
    # The new code first, then the jump to it.
    if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\213\216\240\002\000\000\331\206\050\003\000\000\331\353\330\300\336\371\331\374\330\015\250\262\236\000\331\373\201\301\264\000\000\000\152\003\132\331\001\331\101\010\331\301\330\313\331\301\330\315\336\301\331\031\330\312\331\311\330\313\336\351\331\131\010\203\301\020\112\165\336\017\167\136\311\303' | dd of="$EXE" bs=1 seek="$TILT_CODE" conv=notrunc 2>/dev/null && printf '\351\222\347\007\000' | dd of="$EXE" bs=1 seek="$TILT_JUMP" conv=notrunc 2>/dev/null && [ "$(tilt_bytes)" = "$TILT_NEW e992e70700" ]; then
      say '  let models in the Journal tilt up and down (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
      CHANGED=1
    else
      warn 'Could not update Wow.exe to tilt models. Everything else works.'
    fi
    ;;
  *) say '  note: this Wow.exe is not the standard 3.3.5a build, so models in the Journal turn but do not tilt.' ;;
esac

# ---- Wow.exe guild vault from a menu ----
# The game opens the guild bank only for a guild vault that the player right-clicks; no server message does it. The handler of SMSG_GAMEOBJECT_CUSTOM_ANIM (0x70BECC to 0x70BEEF, with its padding) ignores animations above 3. Now animation 4 runs what a right-click on that object's guild vault runs (0x6D23C0); the next step lets the object be a creature, so mod-tofu-exchange can open the window from Tilly Coinwhistle's menu. Every other animation is handled as before.
VAULT_AT=3191500
VAULT_NEW='74128b4dfc83f904770a740d518bc8e800ffffff33c040c9c38d45f450e8d264fcffebf0'
vault_bytes() { od -An -v -tx1 -j "$VAULT_AT" -N 36 "$EXE" 2>/dev/null | tr -d ' \n'; }
case "$(vault_bytes)" in
  "$VAULT_NEW") ;;
  74108b4dfc83f9047308518bc8e802ffffffb8010000008be55dc3cccccccccccccccccc)
    if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\164\022\213\115\374\203\371\004\167\012\164\015\121\213\310\350\000\377\377\377\063\300\100\311\303\215\105\364\120\350\322\144\374\377\353\360' | dd of="$EXE" bs=1 seek="$VAULT_AT" conv=notrunc 2>/dev/null && [ "$(vault_bytes)" = "$VAULT_NEW" ]; then
      say '  let a menu open the guild bank (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
      CHANGED=1
    else
      warn 'Could not update Wow.exe to open the guild bank from a menu. Everything else works.'
    fi
    ;;
  *) say '  note: this Wow.exe is not the standard 3.3.5a build, so a guild vault called from a menu has to be clicked.' ;;
esac

# ---- Wow.exe guild bank from an NPC ----
# The handler above looks up the animation's object with a type mask of gameobjects only (push 0x20 at 0x70BEBD). With 0x28 it finds units too, so animation 4 sent for a creature opens the guild bank with that creature as the banker. It is one byte, on top of the step above; the client already opens a guild bank from an NPC flagged as a guild banker.
BANKER_AT=3191485
banker_bytes() { od -An -v -tx1 -j "$BANKER_AT" -N 2 "$EXE" 2>/dev/null | tr -d ' \n'; }
if [ "$(vault_bytes)" = "$VAULT_NEW" ] && [ "$(banker_bytes)" = '6a20' ]; then
  if printf '\050' | dd of="$EXE" bs=1 seek="$((BANKER_AT + 1))" conv=notrunc 2>/dev/null && [ "$(banker_bytes)" = '6a28' ]; then
    say '  let an NPC open the guild bank (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
    CHANGED=1
  else
    warn 'Could not update Wow.exe to open the guild bank from an NPC. Everything else works.'
  fi
fi

# ---- Wow.exe flying mounts ----
# A flying mount plays its swimming animations while it is in the air (hovering, flying ahead or back, and strafing), which stock mounts are made for and most retail mounts are not: they paddle. Where the client picks the mount's animation (0x738AF9), it now runs 67 bytes put over a function that nothing calls (0x8C51C5) and 42 over the rest of the name check turned off above (0x6B0F96). A model under Creature\RetailLibrary that flies and does not swim plays the first animation it has of a list (the 40 bytes at 0xAB5700, in the empty end of the read-only data): FlyStand (229) to hover; FlyRun (234), Fly (135), or FlyWalk (233) to fly ahead and back; FlyRunLeft (322) and FlyRunRight (321), or FlyRun, to strafe. Every other model, and swimming, stays as before. The version of 2026-12-27, which only had flying ahead, is brought up to date.
FLY_STOCK='00000000000000000000000000000000000000000000000000000000000000000000000000000000 8b0d9cdec5006a006a016a016a016a015051e8e30e130083c41c83c0575dc3cccccccccccccccccccccc cccccccccccccccccccccc558bec8b4d0885c97505b9ff149e008b450c85c07505b8ff149e00518b4d1068a444a9006a016a0051506800001085e8bcd8eaff83c41c5d e8f2ebfdff'
FLY_OLD='00000000000000000000000000000000000000000000000000000000000000000000000000000000 beea87e90089f025ff0000000f84594221005057e8514e170085c07505c1ee08ebe3960fb6c0c20800cc 807c24042a75358b93cc070000c1ea1583e21180fa107524f6401001741e8b502c8b7a4581cf2020202081ff726574618bba500100000f8495bddeff89d9e9e824e5ff e8c7c61800'
FLY_NEW='e500000000000000ea008700e90000004201ea00000000004101ea0000000000ea008700e9000000 8d34f50057ab000fb70685c00f845b4221005057e8514e170089d985c0750583c602ebe30fb706c20800 8b74240483ee2983fe0477328b93cc070000c1ea167227f6c2087422f6401001741c8b502c8b42450d202020203d726574618bba500100000f8493bddeffe9e824e5ff e8c7c61800'
fly_bytes() { for r in 7028480:40 2818966:42 4998597:67 3374841:5; do od -An -v -tx1 -j "${r%:*}" -N "${r#*:}" "$EXE" 2>/dev/null | tr -d ' \n'; printf ' '; done; }
FLY_KNOWN=0
[ "$(name_bytes)" = b857000000c3 ] && FLY_KNOWN=1
i=0
for r in $(fly_bytes); do
  i=$((i + 1))
  case " $(echo "$FLY_STOCK" | cut -d ' ' -f $i) $(echo "$FLY_OLD" | cut -d ' ' -f $i) $(echo "$FLY_NEW" | cut -d ' ' -f $i) " in *" $r "*) ;; *) FLY_KNOWN=0 ;; esac
done
[ "$i" = 4 ] || FLY_KNOWN=0
if [ "$FLY_KNOWN" != 1 ]; then
  say '  note: this Wow.exe is not the standard 3.3.5a build, so some flying mounts swim in the air.'
elif [ "$(fly_bytes)" != "$FLY_NEW " ]; then
  # The new code first, then the call to it.
  if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\345\000\000\000\000\000\000\000\352\000\207\000\351\000\000\000\102\001\352\000\000\000\000\000\101\001\352\000\000\000\000\000\352\000\207\000\351\000\000\000' | dd of="$EXE" bs=1 seek=7028480 conv=notrunc 2>/dev/null && printf '\215\064\365\000\127\253\000\017\267\006\205\300\017\204\133\102\041\000\120\127\350\121\116\027\000\211\331\205\300\165\005\203\306\002\353\343\017\267\006\302\010\000' | dd of="$EXE" bs=1 seek=2818966 conv=notrunc 2>/dev/null && printf '\213\164\044\004\203\356\051\203\376\004\167\062\213\223\314\007\000\000\301\352\026\162\047\366\302\010\164\042\366\100\020\001\164\034\213\120\054\213\102\105\015\040\040\040\040\075\162\145\164\141\213\272\120\001\000\000\017\204\223\275\336\377\351\350\044\345\377' | dd of="$EXE" bs=1 seek=4998597 conv=notrunc 2>/dev/null && printf '\350\307\306\030\000' | dd of="$EXE" bs=1 seek=3374841 conv=notrunc 2>/dev/null && [ "$(fly_bytes)" = "$FLY_NEW " ]; then
    say '  let retail flying mounts hover, fly, and strafe instead of swim in the air (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
    CHANGED=1
  else
    warn 'Could not update Wow.exe for flying mounts. Everything else works.'
  fi
fi

# ---- Wow.exe flying skills ----
# The stock client refuses a flying mount or flight form in Northrend by itself when Cold Weather Flying is missing, so the server never gets to say which skill it is, and it knows no such rule for the old world. The check of a cast (0x73A40D) now asks only whether the area allows flying and leaves the skill to the server, which names it (module mod-fly-in-old-world, texts in Tofu UI). The check itself (0x7261B0, 78 bytes) also asks for Homeland Flying (900100) in Eastern Kingdoms and Kalimdor, so gray buttons and [flyable] macros are right there too.
SKILL_STOCK='558bec568bf1e81540dfff84c0750732c05e5dc204008b46088b4808c1e904f6c1017423807d0800741d813d8c08bd003b020000751168b5d30000e8c063e1ff83c40484c074c8b0015e5dc20400 f6d02401'
SKILL_NEW='568bf1e81840dfff84c074378b4608f6400810742c807c2408007425a18c08bd003d3b020000740c83f80177146804bc0d00eb0568b5d30000e8c263e1ff59eb02b0015ec20400cccccccccccccc 32c09090'
skill_bytes() { for r in 3298736:78 3381261:4; do od -An -v -tx1 -j "${r%:*}" -N "${r#*:}" "$EXE" 2>/dev/null | tr -d ' \n'; printf ' '; done; }
SKILL_KNOWN=1
i=0
for r in $(skill_bytes); do
  i=$((i + 1))
  case " $(echo "$SKILL_STOCK" | cut -d ' ' -f $i) $(echo "$SKILL_NEW" | cut -d ' ' -f $i) " in *" $r "*) ;; *) SKILL_KNOWN=0 ;; esac
done
[ "$i" = 2 ] || SKILL_KNOWN=0
if [ "$SKILL_KNOWN" != 1 ]; then
  say '  note: this Wow.exe is not the standard 3.3.5a build, so it does not say which flying skill is missing.'
elif [ "$(skill_bytes)" != "$SKILL_NEW " ]; then
  if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\126\213\361\350\030\100\337\377\204\300\164\067\213\106\010\366\100\010\020\164\054\200\174\044\010\000\164\045\241\214\010\275\000\075\073\002\000\000\164\014\203\370\001\167\024\150\004\274\015\000\353\005\150\265\323\000\000\350\302\143\341\377\131\353\002\260\001\136\302\004\000\314\314\314\314\314\314\314' | dd of="$EXE" bs=1 seek=3298736 conv=notrunc 2>/dev/null && printf '\062\300\220\220' | dd of="$EXE" bs=1 seek=3381261 conv=notrunc 2>/dev/null && [ "$(skill_bytes)" = "$SKILL_NEW " ]; then
    say '  let the server name the flying skill you miss (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
    CHANGED=1
  else
    warn 'Could not update Wow.exe for the flying skills. Everything else works.'
  fi
fi

# ---- Wow.exe names of riders ----
# The client writes a name larger on a unit over 4 yards tall, and it measures a rider by the rider's own height times the scale of the mount, so a mount whose model is small and drawn large (Malevolent Drone, 3.5) gives a huge name. The function that works out the size of a name (0x7E5420, 176 bytes with its filler) now divides the mount's scale (unit + 0x990) out again while the unit is mounted (unit + 0x98C). Tall creatures keep their large names.
RIDER_STOCK='558bec83ec18568b75088b46088b4808c1e903f6c10174098bcee89126f3ffeb648b8eb400000085c974486a006a00e8acfa030085c0743b8b8eb40000006a12e86b1f040085c0742a8bb6b4000000576a128d55f4528bcee8b3be04008d78088d45e8508bcee805d3cfffd907d860085feb12d986ac000000d88e98000000d80d503aa300d9052c8d9e005ed8d9dfe0f6c4057a10d80de48c9e00d80d181ba4008be55dc3ddd8d9e88be55dc3cccccc'
RIDER_NEW='5589e583ec18568b75088b4608f6400808741889f1e89626f3ff83be8c09000000746cd8b690090000eb648b8eb400000085c974486a006a00e8a2fa030085c0743b8b8eb40000006a12e8611f040085c0742a8bb6b4000000576a128d55f45289f1e8a9be04008d78088d45e85089f1e8fbd2cfffd907d860085feb12d986ac000000d88e98000000d80d503aa300d9052c8d9e005ed8d9dfe0f6c4057a08d80ddc41a900eb04ddd8d9e889ec5dc3cc'
rider_bytes() { od -An -v -tx1 -j 4081696 -N 176 "$EXE" 2>/dev/null | tr -d ' \n'; }
if [ "$(rider_bytes)" != "$RIDER_STOCK" ] && [ "$(rider_bytes)" != "$RIDER_NEW" ]; then
  say '  note: this Wow.exe is not the standard 3.3.5a build, so names stay large on some mounts.'
elif [ "$(rider_bytes)" = "$RIDER_STOCK" ]; then
  if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\125\211\345\203\354\030\126\213\165\010\213\106\010\366\100\010\010\164\030\211\361\350\226\046\363\377\203\276\214\011\000\000\000\164\154\330\266\220\011\000\000\353\144\213\216\264\000\000\000\205\311\164\110\152\000\152\000\350\242\372\003\000\205\300\164\073\213\216\264\000\000\000\152\022\350\141\037\004\000\205\300\164\052\213\266\264\000\000\000\127\152\022\215\125\364\122\211\361\350\251\276\004\000\215\170\010\215\105\350\120\211\361\350\373\322\317\377\331\007\330\140\010\137\353\022\331\206\254\000\000\000\330\216\230\000\000\000\330\015\120\072\243\000\331\005\054\215\236\000\136\330\331\337\340\366\304\005\172\010\330\015\334\101\251\000\353\004\335\330\331\350\211\354\135\303\314' | dd of="$EXE" bs=1 seek=4081696 conv=notrunc 2>/dev/null && [ "$(rider_bytes)" = "$RIDER_NEW" ]; then
    say '  let names keep their size on every mount (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
    CHANGED=1
  else
    warn 'Could not update Wow.exe for the names of riders. Everything else works.'
  fi
fi

# ---- the login screen ----
# The stock client closes with "Your login interface files are corrupt" when a login screen file is changed. The first part takes the "signature is valid" branch for those files only; the checks of the in-game interface and of addons stay on.
# Data/patch-login.mpq (which WoW does not read under that name) goes to Data/enUS as patch-enUS-T.MPQ only when Wow.exe is patched, and the copy is taken away when it is not. patch-enUS-U.MPQ is the private file with the signup link from the client zip; it is never touched here.
LOGIN_OFF=891869
LOGIN_READY=0
login_bytes() { od -An -tx1 -j "$LOGIN_OFF" -N 20 "$EXE" 2>/dev/null | tr -d ' \n'; }
case "$(login_bytes)" in
  e8febd330083c414eb4e909090ff2485b4a94d00) LOGIN_READY=1 ;;
  e8febd330083c41483f8037734ff2485b4a94d00)
    if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\353\116\220\220\220' | dd of="$EXE" bs=1 seek=$((LOGIN_OFF + 8)) conv=notrunc 2>/dev/null && [ "$(login_bytes)" = e8febd330083c414eb4e909090ff2485b4a94d00 ]; then
      LOGIN_READY=1
      say '  allowed the Tofu login screen (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
      CHANGED=1
    else
      warn 'Could not update Wow.exe for the Tofu login screen. Everything else works.'
    fi
    ;;
  *) say '  note: this Wow.exe is not the standard 3.3.5a build, so it keeps the original login screen.' ;;
esac
# ---- Wow.exe running mounts ----
# A mount's run plays at the rider's speed divided by the speed the model gives for it times its display scale, so mounts drawn small move their legs several times too fast. Where the client takes the model's speed (0x7388F3), a mount under Creature\RetailLibrary in a fast run (Sprint, asked for above 11 yards a second) now counts with at least 9.03 yards a second (the number at 0x8C5208), a stock horse's, so its legs move at a stock horse's pace. The code (0x4DA7F1 and 0x4D0EA1) lies in what the login screen change above skips and in filler between two functions, so it needs that change. Stock mounts and slow ones run as before. The version of 2026-12-27 counted with 11.7, which looked like gliding, and is brought up to date.
RUN_STOCK='e9ed93b4 cccccccccccccccccccccccccc 6804439f006a018d4de851eb1868e4429f006a018d55e852eb0b68c4429f006a018d45e850e8451bfaff83c40c d9859cfeffff'
RUN_OLD='33333b41 d90508528c00dbf1dac1ddd9c3 d9859cfeffff89f03c8f75378b838c09000085c0742d8b402c8b40450d202020203d726574610f848466ffffc3 e8f91edaff90'
RUN_NEW='e17a1041 d90508528c00dbf1dac1ddd9c3 d9859cfeffff89f03c8f75378b838c09000085c0742d8b402c8b40450d202020203d726574610f848466ffffc3 e8f91edaff90'
run_bytes() { for r in 4998664:4 852641:13 891889:45 3374323:6; do od -An -v -tx1 -j "${r%:*}" -N "${r#*:}" "$EXE" 2>/dev/null | tr -d ' \n'; printf ' '; done; }
RUN_KNOWN=$LOGIN_READY
i=0
for r in $(run_bytes); do
  i=$((i + 1))
  case " $(echo "$RUN_STOCK" | cut -d ' ' -f $i) $(echo "$RUN_OLD" | cut -d ' ' -f $i) $(echo "$RUN_NEW" | cut -d ' ' -f $i) " in *" $r "*) ;; *) RUN_KNOWN=0 ;; esac
done
[ "$i" = 4 ] || RUN_KNOWN=0
if [ "$RUN_KNOWN" != 1 ]; then
  say '  note: this Wow.exe is not the standard 3.3.5a build, so some mounts run with very fast legs.'
elif [ "$(run_bytes)" != "$RUN_NEW " ]; then
  # The new code first, then the call to it.
  if { [ -f "$TOFU/Wow.exe.original" ] || cp -p "$EXE" "$TOFU/Wow.exe.original"; } && printf '\341\172\020\101' | dd of="$EXE" bs=1 seek=4998664 conv=notrunc 2>/dev/null && printf '\331\005\010\122\214\000\333\361\332\301\335\331\303' | dd of="$EXE" bs=1 seek=852641 conv=notrunc 2>/dev/null && printf '\331\205\234\376\377\377\211\360\074\217\165\067\213\203\214\011\000\000\205\300\164\055\213\100\054\213\100\105\015\040\040\040\040\075\162\145\164\141\017\204\204\146\377\377\303' | dd of="$EXE" bs=1 seek=891889 conv=notrunc 2>/dev/null && printf '\350\371\036\332\377\220' | dd of="$EXE" bs=1 seek=3374323 conv=notrunc 2>/dev/null && [ "$(run_bytes)" = "$RUN_NEW " ]; then
    say '  let retail mounts run at a stock horse'\''s pace (Wow.exe updated; the original is in Tofu/Wow.exe.original)'
    CHANGED=1
  else
    warn 'Could not update Wow.exe for running mounts. Everything else works.'
  fi
fi

LOGIN_TO="$DATA/enUS/patch-enUS-T.MPQ"
NOTES_TO="$DATA/enUS/patch-enUS-V.MPQ"
LOGIN_SHA=$(grep "^data${TAB}patch-login.mpq$TAB" "$MF.clean" | cut -f 3)
if [ "$LOGIN_READY" = 1 ] && [ -n "$LOGIN_SHA" ] && [ -d "$DATA/enUS" ] && [ -f "$DATA/patch-login.mpq" ]; then
  if [ ! -f "$LOGIN_TO" ] || [ "$(sha256_of "$LOGIN_TO")" != "$LOGIN_SHA" ]; then
    if cp "$DATA/patch-login.mpq" "$LOGIN_TO.part" && mv -f "$LOGIN_TO.part" "$LOGIN_TO"; then
      say '  installed the Tofu login screen'
      CHANGED=1
    else
      warn 'Could not install the Tofu login screen. Everything else works.'
    fi
  fi
else
  rm -f "$LOGIN_TO" "$NOTES_TO"
fi

# ---- the patch notes on the login screen ----
# Writes the signed notes.txt of the "news" release into patch-enUS-V.MPQ: a fixed head, the notes as Lua padded with spaces to 65,536 bytes, and a fixed tail (client-patches/tools/build_login.py in the internal repo makes the two ends). When the notes cannot be read, the last ones stay.
write_login_notes() {
  local t="$TMP/login-notes" size
  news notes > "$t.raw" || return 1
  LC_ALL=C sed 1d "$t.raw" > "$t.text"
  if [ "$(wc -c < "$t.text")" -gt 60000 ]; then head -c 60000 "$t.text" | LC_ALL=C sed '$d' > "$t.cut" && mv -f "$t.cut" "$t.text"; fi
  LC_ALL=C grep -qF ']==]' "$t.text" && return 1
  { printf 'TOFU_NOTES = [==[\n'; cat "$t.text"; printf ']==]\n'; } > "$t.lua"
  size=$(wc -c < "$t.lua")
  {
    printf '%s' 'TVBRGiAAAABhAQEAAAADAEEAAQBBAQEAEAAAAAIAAAA=' | openssl base64 -d -A
    cat "$t.lua"
    head -c $((65536 - size)) /dev/zero | tr '\000' ' '
    printf '%s' 'SW50ZXJmYWNlXEdsdWVYTUxcVG9mdU5vdGVzLmx1YQ0KMzDDeSjZMpi8c2+fsohO6ReiBITEQL/KY797mAznGX4tq7NJ/ymgqwRtAhhRaXbekPkXI9lmPVyaJEfsDNGioLH1Wa2eB78efWF0bGbMJtHqzLUcXVAxybkBUBEt3Sl1MONuW3mEcZ869v6VrNZUgVGvTKQ+9Qj0HQP86gaioiBnxVM9eYtDE779EXRLEXi8JSbUwxobh3KEsesF8sjql68bGWNc7WKM+/6UjqQZWzfFMBsrl2L4uZy4YfHpJ7/jKIt40XErsNYyfBK1pBvZgkmTWdY2WLJnFcXR0/6iMCRf5aGycapVMrb7Z3VDzo3owvwbcEvQwUlMvFiK/l7nAKtnSD2h0wnK07o3+MlxVenAkgW43Qs7n61SpWurPfvo' | openssl base64 -d -A
  } > "$NOTES_TO.part"
  [ "$(wc -c < "$NOTES_TO.part")" -eq 65889 ] || { rm -f "$NOTES_TO.part"; return 1; }
  mv -f "$NOTES_TO.part" "$NOTES_TO"
}
if [ -f "$LOGIN_TO" ]; then write_login_notes || say '  note: the login screen keeps its last patch notes.'; fi

# ---- clean up ----
[ -d "$WOW/Tofu Patches" ] && rm -rf "$WOW/Tofu Patches" && say '  removed the old Tofu Patches folder'
# Cache holds item, creature, and quest data from the server; clear it on a new release so server-side changes show.
OLD_VERSION=''
[ -f "$TOFU/version.txt" ] && OLD_VERSION=$(head -n 1 "$TOFU/version.txt" | tr -d '\r' | tr -d ' ')
if [ "$OLD_VERSION" != "$VERSION" ]; then
  if [ -d "$WOW/Cache" ]; then rm -rf "$WOW/Cache"; say '  cleared the Cache folder (new release)'; fi
else
  say '  kept the Cache folder (same release)'
fi
printf 'Tofu Worldview patches, version %s\r\n' "$VERSION" > "$DATA/Tofu Patch Version.txt"
printf '%s\n' "$VERSION" > "$TOFU/version.txt"

if [ "$CHANGED" = 1 ]; then say "Updated to Tofu Worldview $VERSION."; else say "Up to date ($VERSION)."; fi
start_wow
exit 0
