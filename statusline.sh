#!/usr/bin/env bash
# Claude Code status line.
# Layout: model · effort │ dir │ git │ context bar │ plan limits │ cost · duration │ lines changed
# Kept lean: one jq call, one git call, everything else is bash builtins (forks are slow on Windows).

input=$(cat)

eval "$(jq -r '
  @sh "model=\(.model.display_name // "?")",
  @sh "effort=\(.effort.level // "")",
  @sh "dir=\(.workspace.current_dir // .cwd // "")",
  @sh "ctx=\(.context_window.used_percentage // "")",
  @sh "cost=\(.cost.total_cost_usd // 0)",
  @sh "added=\(.cost.total_lines_added // 0)",
  @sh "removed=\(.cost.total_lines_removed // 0)",
  @sh "duration_ms=\(.cost.total_duration_ms // 0)",
  @sh "five_pct=\(.rate_limits.five_hour.used_percentage // "")",
  @sh "five_reset=\(.rate_limits.five_hour.resets_at // "")",
  @sh "week_pct=\(.rate_limits.seven_day.used_percentage // "")",
  @sh "week_reset=\(.rate_limits.seven_day.resets_at // "")"
' <<<"$input" 2>/dev/null)"

# Defaults, in case jq is missing or failed
model=${model:-?}; cost=${cost:-0}; added=${added:-0}; removed=${removed:-0}; duration_ms=${duration_ms:-0}

# Colours
R=$'\033[0m'; B=$'\033[1m'; D=$'\033[2m'; I=$'\033[3m'; NI=$'\033[23m'
RED=$'\033[31m'; GRN=$'\033[32m'; YEL=$'\033[33m'; BLU=$'\033[34m'
MAG=$'\033[35m'; CYN=$'\033[36m'; ORG=$'\033[38;5;208m'; GRY=$'\033[38;5;244m'
SEP=" ${GRY}│${R} "

# Sets c: green < 50%, yellow < 80%, red above
color_for() {
  if   (( $1 < 50 )); then c=$GRN
  elif (( $1 < 80 )); then c=$YEL
  else                     c=$RED
  fi
}

# Sets REPLY to a path with forward slashes. On Windows (Git Bash/Cygwin) it also gets an
# upper-case drive letter (C:\x, c:/x and /c/x all become C:/x); elsewhere it's left as is.
norm_path() {
  REPLY=${1//\\//}
  [[ $OSTYPE == msys* || $OSTYPE == cygwin* ]] || return   # only Windows needs this
  if   [[ $REPLY =~ ^/([a-zA-Z])(/.*)?$ ]]; then REPLY="${BASH_REMATCH[1]^^}:${BASH_REMATCH[2]}"
  elif [[ $REPLY =~ ^([a-zA-Z]):(.*)$ ]];    then REPLY="${BASH_REMATCH[1]^^}:${BASH_REMATCH[2]}"
  fi
}

out=""

# Model + effort
out+="${B}${MAG}✦ ${model}${R}"
case "$effort" in
  low)    out+=" ${GRY}○ low${R}" ;;
  medium) out+=" ${CYN}◐ medium${R}" ;;
  high)   out+=" ${YEL}● high${R}" ;;
  xhigh)  out+=" ${ORG}◆ xhigh${R}" ;;
  max)    out+=" ${B}${RED}▲ max${R}" ;;
esac

# Directory: ~ for $HOME, full path. Paths over DIR_MAX chars cut folder names to their
# first three letters (after any leading . or _), from the left, until the path fits;
# the last name stays whole. Cut names are italic so they don't read as real names.
DIR_MAX=48
# On Windows the paths arrive as C:\Users\..., while Git Bash's $HOME is /c/Users/...
norm_path "$HOME"; home=$REPLY
norm_path "$dir";  short=$REPLY
[[ -n $home && $short == "$home"* ]] && short="~${short#"$home"}"
if (( ${#short} > DIR_MAX )); then
  IFS='/' read -ra parts <<<"$short"
  shown=("${parts[@]}")
  # parts[0] is ~, the drive (C:) or empty for /; it is never cut
  for ((i = 1; i < ${#parts[@]} - 1 && ${#short} > DIR_MAX; i++)); do
    [[ ${parts[i]} =~ ^[._]*.{0,3} ]]
    [[ $BASH_REMATCH == "${parts[i]}" ]] && continue
    parts[i]=$BASH_REMATCH; shown[i]="${I}${BASH_REMATCH}${NI}"
    printf -v short '%s/' "${parts[@]}"; short=${short%/}
  done
  printf -v short '%s/' "${shown[@]}"; short=${short%/}
fi
out+="${SEP}${B}${BLU}${short}${R}"

# Git: branch, dirty markers, ahead/behind from one status call (parsed in bash, no awk/grep),
# plus one diff call for uncommitted line changes.
if command -v git >/dev/null && st=$(git -C "$dir" --no-optional-locks status --porcelain=v2 --branch 2>/dev/null); then
  branch="" oid="" ahead=0 behind=0 staged=0 modified=0 untracked=0
  while IFS= read -r line; do
    case $line in
      "# branch.head "*) branch=${line#\# branch.head } ;;
      "# branch.oid "*)  oid=${line#\# branch.oid } ;;
      "# branch.ab "*)   ab=${line#\# branch.ab }; ahead=${ab%% *}; ahead=${ahead#+}; behind=${ab##* }; behind=${behind#-} ;;
      [12]" "*)          [[ ${line:2:1} != . ]] && ((staged++)); [[ ${line:3:1} != . ]] && ((modified++)) ;;
      "? "*)             ((untracked++)) ;;
    esac
  done <<<"$st"
  [[ $branch == "(detached)" ]] && branch=${oid:0:7}

  git_part="${GRN}⎇ ${branch}${R}"
  (( staged ))    && git_part+=" ${GRN}+${staged}${R}"
  (( modified ))  && git_part+=" ${YEL}!${modified}${R}"
  (( untracked )) && git_part+=" ${RED}?${untracked}${R}"
  (( ahead ))     && git_part+=" ${CYN}↑${ahead}${R}"
  (( behind ))    && git_part+=" ${MAG}↓${behind}${R}"

  # Uncommitted line changes in tracked files (staged + unstaged, against HEAD;
  # on a repo with no commits yet, just the staged ones)
  if [[ $oid == "(initial)" ]]; then
    numstat=$(git -C "$dir" --no-optional-locks diff --cached --numstat 2>/dev/null)
  else
    numstat=$(git -C "$dir" --no-optional-locks diff HEAD --numstat 2>/dev/null)
  fi
  g_add=0 g_del=0
  while read -r a d _; do
    [[ $a =~ ^[0-9]+$ ]] && { g_add=$((g_add + a)); g_del=$((g_del + d)); }   # binary files show "-"
  done <<<"$numstat"
  (( g_add || g_del )) && git_part+=" ${D}diff${R} ${GRN}+${g_add}${R} ${RED}−${g_del}${R}"
  out+="${SEP}${git_part}"
fi

# Context usage bar
if [[ -n $ctx ]]; then
  printf -v pct '%.0f' "$ctx"
  color_for "$pct"
  filled=$(( (pct + 5) / 10 )); (( filled > 10 )) && filled=10
  bar=""
  for ((i = 0; i < 10; i++)); do
    (( i < filled )) && bar+="█" || bar+="░"
  done
  out+="${SEP}${D}ctx${R} ${c}${bar} ${pct}%${R}"
else
  out+="${SEP}${D}ctx ░░░░░░░░░░ –${R}"
fi

# Plan usage limits: "5h 42% (2h13m) · 7d 18% (3d4h)", coloured like the context bar.
# Sets REPLY (not a subshell: forks are expensive here).
printf -v now '%(%s)T' -1
limit_part() {
  local label=$1 pct left d h m
  printf -v pct '%.0f' "$2"
  color_for "$pct"
  REPLY="${D}${label}${R} ${c}${pct}%${R}"
  [[ $3 =~ ^[0-9]+$ ]] || return   # no reset time: show the percentage only
  left=$(( $3 - now )); (( left < 0 )) && left=0
  d=$(( left / 86400 )); h=$(( left % 86400 / 3600 )); m=$(( left % 3600 / 60 ))
  if   (( d > 0 )); then left="${d}d${h}h"
  elif (( h > 0 )); then left="${h}h${m}m"
  else                   left="${m}m"
  fi
  REPLY+=" ${GRY}(${left})${R}"
}
limits=()
[[ -n $five_pct ]] && { limit_part 5h "$five_pct" "$five_reset"; limits+=("$REPLY"); }
[[ -n $week_pct ]] && { limit_part 7d "$week_pct" "$week_reset"; limits+=("$REPLY"); }
if (( ${#limits[@]} )); then
  out+="${SEP}${limits[0]}"
  (( ${#limits[@]} > 1 )) && out+=" ${GRY}·${R} ${limits[1]}"
fi

# Cost (estimated at API list prices; not what a subscription plan bills)
printf -v cost '%.2f' "$cost"
out+="${SEP}${YEL}\$${cost}${R}"

# Session duration: "47m", "1h23m"
secs=$(( ${duration_ms%.*} / 1000 ))
if (( secs >= 3600 )); then dur="$(( secs / 3600 ))h$(( secs % 3600 / 60 ))m"
else                        dur="$(( secs / 60 ))m"
fi
out+=" ${GRY}·${R} ${CYN}${dur}${R}"

# Lines Claude changed this session
out+="${SEP}${D}edits${R} ${GRN}+${added}${R} ${RED}−${removed}${R}"

printf '%s' "$out"
