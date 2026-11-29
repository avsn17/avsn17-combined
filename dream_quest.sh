#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
#  DREAM QUEST v2 — Kirby-Vibe Study CLI
#  Health reminders (eyes / movement / hydration), spaced repetition,
#  daily quests, streak freezes, Dream Garden, shop, optional AI friend.
#  Requires bash 4+. Optional: curl + jq (AI friend).
# ==============================================================================

if (( BASH_VERSINFO[0] < 4 )); then
  echo "Dream Quest needs bash 4+. (macOS: brew install bash)"
  exit 1
fi

DATA_DIR="${HOME}/.study_quest"
DECKS_DIR="${DATA_DIR}/decks"
USER_FILE="${DATA_DIR}/user.conf"
MUSIC_CONFIG="${DATA_DIR}/music.conf"
AI_CONFIG="${DATA_DIR}/ai.conf"
HEALTH_CONFIG="${DATA_DIR}/health.conf"

RESET="\033[0m"; BOLD="\033[1m"; DIM="\033[2m"
KIRBY_PINK="\033[38;5;218m"; HOT_PINK="\033[38;5;205m"; STAR_GOLD="\033[38;5;227m"
SKY_BLUE="\033[38;5;117m"; DREAM_MINT="\033[38;5;158m"; PEACH="\033[38;5;216m"
BERRY_RED="\033[38;5;204m"; CLOUD_WHITE="\033[38;5;255m"; SOFT_GRAY="\033[38;5;246m"

PERSUASION_HOOKS=(
  "Commitment: you decided to show up. Honor your word to yourself! ★"
  "Identity: every finished sprint is evidence of who you are becoming. ✨"
  "Peak-End: finish this block strong; the ending is what you'll remember! 🌟"
  "Goal-Gradient: the closer the milestone, the faster your drive kicks in! 🚀"
  "Loss-Aversion (gentle): one tiny rep protects your streak. Freezes have your back! 💖"
  "Variable Reward: any completed quest can trigger a surge. Odds are disclosed in the shop! 🎉"
  "Implementation Intention: 'If X, then I will Y' plans beat vague goals! 🗺"
  "Spacing Effect: reviews spread across days beat cramming. Trust the gaps! 🧠"
)

MICRO_CHEERS=(
  "Poyo!! Commitment honored. Your identity just leveled up! ★"
  "Clean completion loop. Your brain loves that! ✨"
  "Peak-end victory locked in! Keep riding that Warp Star! 💫"
  "Momentum compounds. Each rep makes the next one easier! 🔥"
  "You beat your own standard. That's the only benchmark that matters! 🌟"
)

INTERRUPTED=0
TIMER_ELAPSED=0
DRILL_OK=0
SRS_INTERVALS=(0 1 3 7 14 30 60)

# ============================ UTILITIES & UI ==================================

is_codespace() { [[ -n "${CODESPACES:-}" || -n "${GITHUB_CODESPACE_TOKEN:-}" ]]; }
clear_screen() { printf "\033[2J\033[H"; }
hr() { printf "${KIRBY_PINK}★━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━★${RESET}\n"; }

random_hype_quote() { printf '%s' "${PERSUASION_HOOKS[$(( RANDOM % ${#PERSUASION_HOOKS[@]} ))]}"; }
random_micro_cheer() { printf '%s' "${MICRO_CHEERS[$(( RANDOM % ${#MICRO_CHEERS[@]} ))]}"; }

trim() { local s="$1"; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }
clean() { local s="${1//|/ }"; s="${s//$'\n'/ }"; printf '%s' "$s"; }
shuffle() { if command -v shuf >/dev/null 2>&1; then shuf; else sort -R; fi; }

date_to_epoch() {
  date -d "$1" +%s 2>/dev/null || date -j -f "%Y-%m-%d" "$1" +%s 2>/dev/null || echo 0
}
days_between() { echo $(( ( $(date_to_epoch "$2") - $(date_to_epoch "$1") + 43200 ) / 86400 )); }
today_n() { echo $(( $(date_to_epoch "$(date +%Y-%m-%d)") / 86400 )); }

print_banner() {
  clear_screen
  printf "${KIRBY_PINK}${BOLD}"
  cat <<'EOF'
    ____                            ____                  __ 
   / __ \________  ____ _____ ___  / __ \__  _____  _____/ /_
  / / / / ___/ _ \/ __ `/ __ `__ \/ / / / / / / _ \/ ___/ __/
 / /_/ / /  /  __/ /_/ / / / / / / /_/ / /_/ /  __(__  ) /_  
/_____/_/   \___/\__,_/_/ /_/ /_/\___\_\__,_/\___/____/\__/  
EOF
  local env_tag="LOCAL"
  if is_codespace; then env_tag="CODESPACE"; fi
  printf "${STAR_GOLD}     (っ^‿^)っ  ✦ DREAM LAND [%s] • POYO! ✦  <(^‿^<)${RESET}\n" "$env_tag"
  printf "${DREAM_MINT}     %s${RESET}\n" "$(random_hype_quote)"
  if [[ -n "${IDENTITY:-}" ]]; then
    printf "${SKY_BLUE}     I am someone who %s.${RESET}\n" "$IDENTITY"
  fi
}

toast_success() { printf "${DREAM_MINT}${BOLD}★ %s${RESET}\n" "$1"; }
toast_warn()    { printf "${STAR_GOLD}${BOLD}✦ %s${RESET}\n" "$1"; }
toast_error()   { printf "${PEACH}${BOLD}✿ %s${RESET}\n" "$1"; }
toast_info()    { printf "${SKY_BLUE}☁ %s${RESET}\n" "$1"; }

celebrate_victory() {
  local headline="$1"
  local frames=(
    "  .  *  .   (っ^‿^)っ   .  *  .  "
    "  *  ✦  *   <(^‿^<)   *  ✦  *  "
    "  ✦  ★  ✦   \\(^‿^)/   ✦  ★  ✦  "
  )
  echo ""
  local f
  for f in "${frames[@]}"; do
    printf "\r${STAR_GOLD}${BOLD}%s${RESET}" "$f"
    sleep 0.22
  done
  printf "\n${HOT_PINK}${BOLD}  🎉 %s 🎉${RESET}\n" "$headline"
  printf "${DREAM_MINT}  %s${RESET}\n\n" "$(random_micro_cheer)"
}

render_bar() {
  local current="$1" max="$2" width="${3:-28}" i filled empty bar_fill="" bar_empty=""
  if (( max <= 0 )); then max=1; fi
  if (( current > max )); then current=$max; fi
  if (( current < 0 )); then current=0; fi
  filled=$(( current * width / max )); empty=$(( width - filled ))
  for ((i=0; i<filled; i++)); do bar_fill+="●"; done
  for ((i=0; i<empty; i++)); do bar_empty+="○"; done
  printf "${HOT_PINK}%s${SOFT_GRAY}%s${RESET}" "$bar_fill" "$bar_empty"
}

pause_prompt() {
  echo ""
  printf "${DIM}Press [Enter] when you're ready for your next win...${RESET}"
  read -r || true
}

# run_timer <seconds> <label> [health_ticks=1]; returns 0 if finished, 1 if Ctrl+C
run_timer() {
  local total="$1" label="$2" hticks="${3:-1}" start end now elapsed rem
  INTERRUPTED=0; TIMER_ELAPSED=0
  trap 'INTERRUPTED=1' INT
  start=$(date +%s); end=$(( start + total ))
  while :; do
    now=$(date +%s); elapsed=$(( now - start ))
    if (( elapsed > total )); then elapsed=$total; fi
    rem=$(( end - now )); if (( rem < 0 )); then rem=0; fi
    TIMER_ELAPSED=$elapsed
    printf "\r  ${STAR_GOLD}%s${RESET} " "$label"
    render_bar "$elapsed" "$total" 26
    printf "  ${BOLD}${STAR_GOLD}%02d:%02d${RESET} left " "$(( rem / 60 ))" "$(( rem % 60 ))"
    if (( hticks == 1 )); then health_tick; fi
    if (( rem == 0 || INTERRUPTED == 1 )); then break; fi
    sleep 1 || true
  done
  trap - INT
  echo ""
  (( INTERRUPTED == 0 ))
}

on_exit() {
  if [[ -n "${PROFILE_FILE:-}" && -n "${XP:-}" ]]; then save_profile || true; fi
}

# ======================= INIT, PROFILE, CONFIG ================================

init_storage() {
  mkdir -p "$DATA_DIR" "$DECKS_DIR"
  chmod 700 "$DATA_DIR" 2>/dev/null || true
  seed_default_decks
}

seed_default_decks() {
  local dream_deck="${DECKS_DIR}/copy_ability_basics.txt"
  if [[ ! -f "$dream_deck" ]]; then
    cat <<'EOF' > "$dream_deck"
Git command to create and switch to a new branch?|git checkout -b
HTTP status code for Not Found?|404
Big-O average lookup time for a hash table?|O(1)
Linux command to search text using regex?|grep
Port number commonly used for HTTPS?|443
EOF
  fi
}

load_user_config() {
  if [[ ! -f "$USER_FILE" ]]; then
    print_banner
    hr
    printf "${BOLD}${CLOUD_WHITE}Poyo! Let's set up your Hero Profile!${RESET}\n"
    read -rp "Enter your username: " USERNAME
    USERNAME="${USERNAME:-kirby_star}"
    USERNAME="${USERNAME//[^a-zA-Z0-9_-]/_}"
    printf 'USERNAME=%q\n' "$USERNAME" > "$USER_FILE"
  else
    # shellcheck disable=SC1090
    source "$USER_FILE"
  fi

  PROFILE_FILE="${DATA_DIR}/${USERNAME}.env"
  SESSIONS_DB="${DATA_DIR}/${USERNAME}_sessions.db"
  TOPICS_DB="${DATA_DIR}/${USERNAME}_topics.db"
  GADGETS_FILE="${DATA_DIR}/${USERNAME}_gadgets.txt"
  REWARDS_FILE="${DATA_DIR}/${USERNAME}_rewards.log"
  HISTORY_FILE="${DATA_DIR}/${USERNAME}_history.log"
  TASKS_FILE="${DATA_DIR}/${USERNAME}_tasks.txt"
  AI_MEM_FILE="${DATA_DIR}/${USERNAME}_ai_memory.txt"
  SRS_DB="${DATA_DIR}/${USERNAME}_srs.db"
  touch "$SESSIONS_DB" "$TOPICS_DB" "$GADGETS_FILE" "$REWARDS_FILE" "$HISTORY_FILE" \
        "$TASKS_FILE" "$AI_MEM_FILE" "$SRS_DB"
}

profile_defaults() {
  XP="${XP:-0}"; STREAK="${STREAK:-0}"; BEST_STREAK="${BEST_STREAK:-$STREAK}"
  SESSIONS="${SESSIONS:-0}"; TOTAL_MINS="${TOTAL_MINS:-0}"
  CARDS_MASTERED="${CARDS_MASTERED:-0}"; WINS_CLEARED="${WINS_CLEARED:-0}"
  COMBO="${COMBO:-1}"; LAST_DAY="${LAST_DAY:-}"
  LAST_TOPIC="${LAST_TOPIC:-None yet}"; LAST_MOOD="${LAST_MOOD:-Energized}"
  FRIEND_NOTE="${FRIEND_NOTE:-Keep shining!}"
  FREEZES="${FREEZES:-0}"; BREAKS_TAKEN="${BREAKS_TAKEN:-0}"; TREES="${TREES:-0}"
  DAY_KEY="${DAY_KEY:-}"; Q_MINS="${Q_MINS:-0}"; Q_CARDS="${Q_CARDS:-0}"
  Q_BREAKS="${Q_BREAKS:-0}"; Q_CLAIMED="${Q_CLAIMED:-0}"
  IDENTITY="${IDENTITY:-shows up for my future self}"
}

load_profile() {
  if [[ ! -f "$PROFILE_FILE" ]]; then
    XP=20
    STREAK=0; BEST_STREAK=0; SESSIONS=0; TOTAL_MINS=0; CARDS_MASTERED=0; WINS_CLEARED=0
    COMBO=1; LAST_DAY=""; LAST_TOPIC="None yet"; LAST_MOOD="Energized"
    FRIEND_NOTE="Just starting our adventure together!"
    FREEZES=0; BREAKS_TAKEN=0; TREES=0; DAY_KEY=""; Q_MINS=0; Q_CARDS=0; Q_BREAKS=0; Q_CLAIMED=0
    echo ""
    printf "${CLOUD_WHITE}Finish this sentence (identity-based habits stick best):${RESET}\n"
    read -rp "  I am someone who ... " IDENTITY
    IDENTITY="$(clean "${IDENTITY:-shows up for my future self}")"
    toast_success "You start with a 20 SP head start. Your journey is already underway!"
    save_profile
  else
    # shellcheck disable=SC1090
    source "$PROFILE_FILE"
    profile_defaults
  fi
  roll_daily
}

save_profile() {
  if (( STREAK > BEST_STREAK )); then BEST_STREAK="$STREAK"; fi
  cat <<EOF > "$PROFILE_FILE"
XP=${XP}
STREAK=${STREAK}
BEST_STREAK=${BEST_STREAK}
SESSIONS=${SESSIONS}
TOTAL_MINS=${TOTAL_MINS}
CARDS_MASTERED=${CARDS_MASTERED}
WINS_CLEARED=${WINS_CLEARED}
COMBO=${COMBO}
FREEZES=${FREEZES}
BREAKS_TAKEN=${BREAKS_TAKEN}
TREES=${TREES}
DAY_KEY=$(printf '%q' "$DAY_KEY")
Q_MINS=${Q_MINS}
Q_CARDS=${Q_CARDS}
Q_BREAKS=${Q_BREAKS}
Q_CLAIMED=${Q_CLAIMED}
LAST_DAY=$(printf '%q' "$LAST_DAY")
LAST_TOPIC=$(printf '%q' "$LAST_TOPIC")
LAST_MOOD=$(printf '%q' "$LAST_MOOD")
FRIEND_NOTE=$(printf '%q' "$FRIEND_NOTE")
IDENTITY=$(printf '%q' "$IDENTITY")
EOF
}

roll_daily() {
  local t
  t=$(date +%Y-%m-%d)
  if [[ "$DAY_KEY" != "$t" ]]; then
    DAY_KEY="$t"; Q_MINS=0; Q_CARDS=0; Q_BREAKS=0; Q_CLAIMED=0; COMBO=1
    save_profile
  fi
}

has_gadget() { grep -qx "$1" "$GADGETS_FILE" 2>/dev/null; }

owned_gadgets_display() {
  local s="" g
  while IFS= read -r g; do
    case "$g" in
      turbo_warp)    s+="🚀 Turbo Warp  " ;;
      lucky_clover)  s+="🍀 Lucky Clover  " ;;
      sparkle_crown) s+="👑 Sparkle Crown  " ;;
    esac
  done < "$GADGETS_FILE"
  if (( FREEZES > 0 )); then s+="🧊 Streak Freeze x${FREEZES}  "; fi
  if [[ -z "$s" ]]; then s="None yet — visit the Gadget Shop!"; fi
  printf '%s' "$s"
}

record_session_to_profile() {
  local mode="$1" topic mins="$3" sp_earned="$4" reflection ts
  topic="$(clean "$2")"; reflection="$(clean "${5:-Felt great!}")"
  ts=$(date '+%Y-%m-%d %H:%M:%S')
  LAST_TOPIC="$topic"; LAST_MOOD="$reflection"
  printf '%s|%s|%s|%s|%s|%s\n' "$ts" "$mode" "$topic" "$mins" "$sp_earned" "$reflection" >> "$SESSIONS_DB"
  printf '%s|%s|%s\n' "$topic" "$mins" "$ts" >> "$TOPICS_DB"
  printf '%s | hero=%s | mode=%s | topic="%s" | mins=%s | +%sSP | note="%s" | total_sp=%d\n' \
    "$ts" "$USERNAME" "$mode" "$topic" "$mins" "$sp_earned" "$reflection" "$XP" >> "$HISTORY_FILE"
  save_profile
}

get_top_topics_summary() {
  if [[ ! -s "$TOPICS_DB" ]]; then echo "None yet"; return 0; fi
  awk -F'|' '{mins[$1]+=$2; cnt[$1]++} END {for (t in mins) printf "%s (%dm, %dx), ", t, mins[t], cnt[t]}' "$TOPICS_DB" \
    | sed 's/, $//'
}

load_music_config() {
  if [[ ! -f "$MUSIC_CONFIG" ]]; then
    echo ""
    toast_info "Set your Victory Dance song (reward cue!) to autoplay after every session."
    read -rp "Victory track path/URL (leave blank to skip): " MUSIC_TRACK
    printf 'MUSIC_TRACK=%q\n' "${MUSIC_TRACK:-}" > "$MUSIC_CONFIG"
  else
    # shellcheck disable=SC1090
    source "$MUSIC_CONFIG"
  fi
}

load_ai_config() {
  AI_API_KEY="${OPENAI_API_KEY:-}"
  AI_BASE_URL="${OPENAI_BASE_URL:-https://api.openai.com/v1}"
  AI_MODEL="${OPENAI_MODEL:-gpt-4o-mini}"
  AI_PERSONA="${AI_PERSONA:-Warm, Loyal Dream Land Encouragement Best Friend}"
  if [[ -f "$AI_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$AI_CONFIG"
  fi
}

save_ai_config() {
  ( umask 077
    cat <<EOF > "$AI_CONFIG"
AI_API_KEY=$(printf '%q' "$AI_API_KEY")
AI_BASE_URL=$(printf '%q' "$AI_BASE_URL")
AI_MODEL=$(printf '%q' "$AI_MODEL")
AI_PERSONA=$(printf '%q' "$AI_PERSONA")
EOF
  )
}

# ================= HEALTH REMINDERS (eyes / movement / water) =================

load_health_config() {
  HEALTH_ON=1; EYE_MIN=20; WATER_MIN=45; MOVE_MIN=50; HEALTH_BELL=1; HEALTH_NOTIFY=1
  if [[ -f "$HEALTH_CONFIG" ]]; then
    # shellcheck disable=SC1090
    source "$HEALTH_CONFIG"
  fi
  local n; n=$(date +%s)
  HLAST_EYES=$n; HLAST_WATER=$n; HLAST_MOVE=$n; HPENDING=""
}

save_health_config() {
  cat <<EOF > "$HEALTH_CONFIG"
HEALTH_ON=${HEALTH_ON}
EYE_MIN=${EYE_MIN}
WATER_MIN=${WATER_MIN}
MOVE_MIN=${MOVE_MIN}
HEALTH_BELL=${HEALTH_BELL}
HEALTH_NOTIFY=${HEALTH_NOTIFY}
EOF
}

health_get_last() { case "$1" in eyes) echo "$HLAST_EYES" ;; water) echo "$HLAST_WATER" ;; move) echo "$HLAST_MOVE" ;; esac; }
health_interval() { case "$1" in eyes) echo "$EYE_MIN" ;; water) echo "$WATER_MIN" ;; move) echo "$MOVE_MIN" ;; esac; }
health_label() { case "$1" in eyes) echo "👀 Eyes" ;; water) echo "💧 Water" ;; move) echo "🧘 Move" ;; esac; }
health_tip() {
  case "$1" in
    eyes)  echo "👀 Eye break! 20-20-20: look at something ~20 ft (6 m) away for 20 seconds and blink slowly." ;;
    water) echo "💧 Hydration! Take a few sips of water." ;;
    move)  echo "🧘 Movement! Stand up, roll your shoulders, stretch neck and wrists, walk 1-2 minutes." ;;
  esac
}

health_due() {
  if (( HEALTH_ON != 1 )); then return 0; fi
  local n k last iv
  n=$(date +%s)
  for k in eyes water move; do
    last=$(health_get_last "$k"); iv=$(health_interval "$k")
    if (( n - last >= iv * 60 )); then printf '%s ' "$k"; fi
  done
  return 0
}

health_notify() {
  local k="$1" quiet="${2:-}" msg
  msg="$(health_tip "$k")"
  if (( HEALTH_BELL == 1 )); then printf '\a'; fi
  if (( HEALTH_NOTIFY == 1 )); then
    if command -v notify-send >/dev/null 2>&1; then
      notify-send "Dream Quest" "$msg" >/dev/null 2>&1 || true
    elif command -v osascript >/dev/null 2>&1; then
      osascript -e "display notification \"${msg}\" with title \"Dream Quest\"" >/dev/null 2>&1 || true
    fi
  fi
  if [[ -z "$quiet" ]]; then
    printf "\n${STAR_GOLD}${BOLD}  ⏰ CARE ALERT:${RESET} ${DREAM_MINT}%s${RESET}\n" "$msg"
  fi
  return 0
}

health_tick() {
  local quiet="${1:-}" k
  for k in $(health_due); do
    case " $HPENDING " in
      *" $k "*) continue ;;
    esac
    HPENDING+="$k "
    health_notify "$k" "$quiet"
  done
  return 0
}

health_complete() {
  local k="$1" p new=""
  case "$k" in
    eyes) HLAST_EYES=$(date +%s) ;;
    water) HLAST_WATER=$(date +%s) ;;
    move) HLAST_MOVE=$(date +%s) ;;
  esac
  for p in $HPENDING; do
    if [[ "$p" != "$k" ]]; then new+="$p "; fi
  done
  HPENDING="$new"
  BREAKS_TAKEN=$(( BREAKS_TAKEN + 1 )); Q_BREAKS=$(( Q_BREAKS + 1 ))
  add_xp_raw 5
  toast_success "$(health_label "$k") break logged (+5 SP). Future you says thanks!"
  check_daily_chest
  save_profile
}

health_checkin() {
  if [[ -z "${HPENDING// /}" ]]; then return 0; fi
  local p ans
  echo ""
  toast_info "Care check-in (honor system, it's for you!)"
  for p in $HPENDING; do
    read -rp "  $(health_label "$p") done? [y/N] " ans || true
    if [[ "${ans,,}" == y* ]]; then health_complete "$p"; fi
  done
  return 0
}

health_status_line() {
  local k="$1" n last iv mins
  n=$(date +%s); last=$(health_get_last "$k"); iv=$(health_interval "$k")
  mins=$(( (last + iv * 60 - n) / 60 ))
  if (( mins <= 0 )); then printf "${BERRY_RED}${BOLD}DUE NOW${RESET}"; else printf "in %dm" "$mins"; fi
}

health_next_min() {
  local n k last iv t best=99999
  n=$(date +%s)
  for k in eyes water move; do
    last=$(health_get_last "$k"); iv=$(health_interval "$k")
    t=$(( (last + iv * 60 - n) / 60 ))
    if (( t < best )); then best=$t; fi
  done
  printf '%d' "$best"
}

run_eye_reset() {
  echo ""; toast_info "Look at something far away (out a window if you can). Blink slowly 10 times."
  run_timer 20 "👀" 0 || true
  health_complete eyes
}

run_move_routine() {
  echo ""; toast_info "Guided movement break (~100 sec). Ctrl+C skips a step."
  local steps=(
    "Neck: slow tilt left, then right"
    "Shoulders: big backward rolls"
    "Wrists & fingers: circles, then gentle stretch"
    "Stand tall: reach overhead, side-bend each way"
    "March in place or walk around the room"
  )
  local s
  for s in "${steps[@]}"; do
    printf "${PEACH}  → %s${RESET}\n" "$s"
    run_timer 20 "🧘" 0 || true
  done
  health_complete move
}

run_hydrate() {
  echo ""; toast_info "Go grab some water."
  read -rp "Press [Enter] after a few sips..." _ || true
  health_complete water
}

run_break_routine() { run_eye_reset; run_move_routine; run_hydrate; }

health_settings() {
  echo ""
  printf "${BOLD}Reminder settings${RESET} (currently %s)\n" "$( (( HEALTH_ON == 1 )) && echo ON || echo OFF )"
  local v label var cur val
  read -rp "Reminders on? [y/n, Enter keeps]: " v || true
  if [[ "${v,,}" == y* ]]; then HEALTH_ON=1; elif [[ "${v,,}" == n* ]]; then HEALTH_ON=0; fi
  for label in "Eye break|EYE_MIN" "Hydration|WATER_MIN" "Movement|MOVE_MIN"; do
    var="${label#*|}"; cur="${!var}"
    read -rp "${label%|*} every N minutes [${cur}]: " val || true
    if [[ "$val" =~ ^[0-9]+$ ]] && (( val >= 5 && val <= 240 )); then printf -v "$var" '%s' "$val"; fi
  done
  read -rp "Terminal bell? [y/n, Enter keeps]: " v || true
  if [[ "${v,,}" == y* ]]; then HEALTH_BELL=1; elif [[ "${v,,}" == n* ]]; then HEALTH_BELL=0; fi
  read -rp "Desktop notifications (if available)? [y/n, Enter keeps]: " v || true
  if [[ "${v,,}" == y* ]]; then HEALTH_NOTIFY=1; elif [[ "${v,,}" == n* ]]; then HEALTH_NOTIFY=0; fi
  save_health_config
  toast_success "Care reminder settings saved!"
}

run_care_center() {
  local c
  while true; do
    print_banner; render_hud
    printf "${BOLD}${DREAM_MINT}💧 CARE CENTER — eyes, body & water${RESET}\n\n"
    printf "  ${KIRBY_PINK}[1]${RESET} 👀 Eye reset (20-20-20)        %b\n" "$(health_status_line eyes)"
    printf "  ${KIRBY_PINK}[2]${RESET} 🧘 Movement break (~2 min)      %b\n" "$(health_status_line move)"
    printf "  ${KIRBY_PINK}[3]${RESET} 💧 Hydration                    %b\n" "$(health_status_line water)"
    printf "  ${KIRBY_PINK}[4]${RESET} ✨ Full reset (all three)\n"
    printf "  ${KIRBY_PINK}[5]${RESET} ⚙  Reminder settings\n"
    printf "  ${SOFT_GRAY}[b]${RESET} Back\n\n"
    printf "${DIM}Each break = +5 SP and counts toward your daily Care quest. Tips are general wellness habits, not medical advice.${RESET}\n"
    read -rp "Choose: " c || return 0
    case "$c" in
      1) run_eye_reset; pause_prompt ;;
      2) run_move_routine; pause_prompt ;;
      3) run_hydrate; pause_prompt ;;
      4) run_break_routine; pause_prompt ;;
      5) health_settings; pause_prompt ;;
      b|B) break ;;
    esac
  done
}

# ================= GAMIFICATION: XP, STREAKS, QUESTS, GARDEN ==================

calc_level() { echo $(( ($1 / 100) + 1 )); }

calc_rank() {
  local lvl="$1"
  if   (( lvl >= 20 )); then echo "Star Rod Champion"
  elif (( lvl >= 15 )); then echo "Ultra Sword Hero"
  elif (( lvl >= 10 )); then echo "Mirror Mage"
  elif (( lvl >= 6 ));  then echo "Fighter Kirby"
  elif (( lvl >= 3 ));  then echo "Beam Apprentice"
  else echo "Puffball Novice"
  fi
}

get_milestone() {
  local m
  for m in 30 60 120 300 600 1200 3000; do
    if (( TOTAL_MINS < m )); then
      printf 'Next milestone: %d focus mins (%d to go)' "$m" "$(( m - TOTAL_MINS ))"
      return 0
    fi
  done
  printf 'All milestones cleared. Legend!'
}

get_badges() {
  local badges=()
  if (( SESSIONS >= 1 ));        then badges+=("⭐ First Sparkle"); fi
  if (( STREAK >= 3 ));          then badges+=("🔥 3-Day Warp"); fi
  if (( STREAK >= 7 ));          then badges+=("👑 Fountain Hero"); fi
  if (( TOTAL_MINS >= 60 ));     then badges+=("🍅 Maxim Tomato"); fi
  if (( CARDS_MASTERED >= 10 )); then badges+=("🧠 Memory Star"); fi
  if (( WINS_CLEARED >= 5 ));    then badges+=("🌈 Joy Collector"); fi
  if (( BREAKS_TAKEN >= 5 ));    then badges+=("💧 Care Bear"); fi
  if (( TREES >= 10 ));          then badges+=("🌳 Grove Keeper"); fi
  if (( XP >= 500 ));            then badges+=("💎 500 Star Gems"); fi
  if (( ${#badges[@]} == 0 )); then
    echo "Ready to unlock your first shiny star!"
  else
    printf "%s  " "${badges[@]}"
  fi
}

update_streak() {
  local today gap missed
  today=$(date +%Y-%m-%d)
  if [[ "$LAST_DAY" == "$today" ]]; then return 0; fi
  if [[ -z "$LAST_DAY" ]]; then
    STREAK=1
  else
    gap=$(days_between "$LAST_DAY" "$today")
    if (( gap == 1 )); then
      STREAK=$(( STREAK + 1 ))
    elif (( gap > 1 )); then
      missed=$(( gap - 1 ))
      if (( FREEZES >= missed )); then
        FREEZES=$(( FREEZES - missed )); STREAK=$(( STREAK + 1 ))
        toast_info "🧊 ${missed} Streak Freeze(s) protected your streak while you were away!"
      else
        STREAK=1
        toast_info "Fresh start today. Your best streak (${BEST_STREAK}) stays on your record!"
      fi
    fi
  fi
  LAST_DAY="$today"
  if (( STREAK > BEST_STREAK )); then BEST_STREAK="$STREAK"; fi
  if (( STREAK > 0 && STREAK % 7 == 0 && FREEZES < 2 )); then
    FREEZES=$(( FREEZES + 1 )); toast_success "🧊 7-day milestone! You earned a Streak Freeze."
  fi
}

add_xp_raw() {
  local amt="$1" old new
  old=$(calc_level "$XP"); XP=$(( XP + amt )); new=$(calc_level "$XP")
  if (( new > old )); then
    celebrate_victory "NEW COPY ABILITY UNLOCKED! LEVEL ${new}: $(calc_rank "$new")!"
  fi
  return 0
}

award_xp() {
  local base="$1" surge_chance=4 variable_bonus=0 gadget_flat=0 boosted
  if has_gadget "lucky_clover"; then surge_chance=2; fi
  if (( RANDOM % surge_chance == 0 )); then variable_bonus=20; fi
  if has_gadget "turbo_warp";    then gadget_flat=$(( gadget_flat + 10 )); fi
  if has_gadget "sparkle_crown"; then gadget_flat=$(( gadget_flat + 15 )); fi
  boosted=$(( (base + variable_bonus + gadget_flat) * COMBO ))

  if (( variable_bonus > 0 )); then
    toast_success "LUCKY SURGE (+${variable_bonus}) + gadgets (+${gadget_flat}) -> +${boosted} SP (${COMBO}x combo)!"
  elif (( gadget_flat > 0 || COMBO > 1 )); then
    toast_success "+${boosted} Star Points (gadgets +${gadget_flat}, ${COMBO}x combo)!"
  else
    toast_success "+${boosted} Star Points collected!"
  fi
  add_xp_raw "$boosted"
  if (( COMBO < 5 )); then COMBO=$(( COMBO + 1 )); fi
}

quest_fmt() {
  if (( $1 >= $2 )); then printf '✔'; else printf '%d/%d%s' "$1" "$2" "$3"; fi
}

check_daily_chest() {
  if (( Q_CLAIMED == 0 && Q_MINS >= 25 && Q_CARDS >= 10 && Q_BREAKS >= 2 )); then
    Q_CLAIMED=1
    local bonus=$(( 40 + RANDOM % 41 ))
    celebrate_victory "DAILY QUESTS CLEARED — CHEST OPENED!"
    add_xp_raw "$bonus"
    toast_success "Chest bonus: +${bonus} SP (always 40-80)."
    save_profile
  fi
  return 0
}

render_garden() {
  local shown=$(( TREES > 30 ? 30 : TREES )) i out=""
  for ((i=1; i<=shown; i++)); do
    if (( i % 7 == 0 )); then out+="🌸"; elif (( i % 2 )); then out+="🌳"; else out+="🌲"; fi
  done
  if [[ -z "$out" ]]; then out="🌱 (finish a focus sprint to plant your first tree)"; fi
  printf '%s' "$out"
  if (( TREES > 30 )); then printf ' +%d more' "$(( TREES - 30 ))"; fi
}

# ================================= SHOP =======================================

run_gadget_and_rewards_shop() {
  local shop_choice
  while true; do
    print_banner; render_hud
    printf "${BOLD}${STAR_GOLD}🛍  GADGET SHOP & REWARD VAULT${RESET} ${DIM}[Balance: %d SP]${RESET}\n\n" "$XP"
    printf "${BOLD}${CLOUD_WHITE}Permanent upgrades:${RESET}\n"
    if has_gadget "turbo_warp"; then
      printf "  ${DIM}[OWNED] 🚀 Turbo Warp Thrusters — +10 SP on every award${RESET}\n"
    else
      printf "  ${KIRBY_PINK}[1]${RESET} 🚀 Turbo Warp Thrusters  ${STAR_GOLD}(80 SP)${RESET}  — +10 SP on every award\n"
    fi
    if has_gadget "lucky_clover"; then
      printf "  ${DIM}[OWNED] 🍀 Lucky Star Clover — surge odds 25%% -> 50%%${RESET}\n"
    else
      printf "  ${DREAM_MINT}[2]${RESET} 🍀 Lucky Star Clover     ${STAR_GOLD}(100 SP)${RESET} — Lucky Surge (+20) odds 25%% -> 50%%\n"
    fi
    printf "  ${SKY_BLUE}[3]${RESET} 🧊 Streak Freeze         ${STAR_GOLD}(120 SP)${RESET} — covers 1 missed day (you hold %d/2)\n" "$FREEZES"
    if has_gadget "sparkle_crown"; then
      printf "  ${DIM}[OWNED] 👑 Sparkle Crown — +15 SP on every award${RESET}\n"
    else
      printf "  ${HOT_PINK}[4]${RESET} 👑 Sparkle Crown         ${STAR_GOLD}(200 SP)${RESET} — +15 SP on every award\n"
    fi
    echo ""
    printf "${BOLD}${CLOUD_WHITE}Real-life treats (you decide when to enjoy them):${RESET}\n"
    printf "  ${PEACH}[5]${RESET} ☕ Cozy coffee / matcha / snack     ${STAR_GOLD}(60 SP)${RESET}\n"
    printf "  ${PEACH}[6]${RESET} 🎮 20-min guilt-free gaming/anime   ${STAR_GOLD}(110 SP)${RESET}\n"
    printf "  ${PEACH}[7]${RESET} 🛍  Wish-list / self-care token      ${STAR_GOLD}(180 SP)${RESET}\n"
    printf "  ${SOFT_GRAY}[b]${RESET} Back\n\n"
    read -rp "Choose: " shop_choice || return 0

    case "$shop_choice" in
      1|2|4)
        local gid cost gname
        case "$shop_choice" in
          1) gid="turbo_warp";    cost=80;  gname="TURBO WARP THRUSTERS" ;;
          2) gid="lucky_clover";  cost=100; gname="LUCKY STAR CLOVER" ;;
          4) gid="sparkle_crown"; cost=200; gname="SPARKLE CROWN" ;;
        esac
        if has_gadget "$gid"; then toast_warn "You already own that!"
        elif (( XP >= cost )); then
          XP=$(( XP - cost )); echo "$gid" >> "$GADGETS_FILE"; save_profile
          celebrate_victory "UNLOCKED: ${gname}!"
        else toast_error "Need ${cost} SP (you have ${XP} SP)."
        fi
        pause_prompt ;;
      3)
        if (( FREEZES >= 2 )); then toast_warn "Max 2 freezes held."
        elif (( XP >= 120 )); then
          XP=$(( XP - 120 )); FREEZES=$(( FREEZES + 1 )); save_profile
          celebrate_victory "STREAK FREEZE READY! (${FREEZES}/2)"
        else toast_error "Need 120 SP (you have ${XP} SP)."
        fi
        pause_prompt ;;
      5|6|7)
        local cost=60 reward_name="Cozy Snack / Drink Break"
        if [[ "$shop_choice" == "6" ]]; then cost=110; reward_name="20-Min Guilt-Free Treat"; fi
        if [[ "$shop_choice" == "7" ]]; then cost=180; reward_name="Self-Care Wish-List Token"; fi
        if (( XP >= cost )); then
          XP=$(( XP - cost )); save_profile
          printf '%s | hero=%s | reward="%s" | spent=%dSP\n' \
            "$(date '+%Y-%m-%d %H:%M:%S')" "$USERNAME" "$reward_name" "$cost" >> "$REWARDS_FILE"
          celebrate_victory "REWARD CLAIMED: ${reward_name}!"
          toast_success "You earned this, ${USERNAME}! Enjoy it guilt-free!"
          play_post_session_music
        else toast_error "Need ${cost} SP for '${reward_name}' (you have ${XP} SP)."
        fi
        pause_prompt ;;
      b|B) break ;;
    esac
  done
}

play_post_session_music() {
  if [[ -z "${MUSIC_TRACK:-}" ]]; then return 0; fi
  echo ""
  printf "${HOT_PINK}${BOLD}♫ Kirby Victory Dance! Track:${RESET} ${DIM}%s${RESET}\n" "$MUSIC_TRACK"
  if is_codespace; then
    toast_info "Codespace: audio may be headless; trying CLI players if present."
  fi
  if   command -v mpg123 >/dev/null 2>&1; then mpg123 -q "$MUSIC_TRACK" >/dev/null 2>&1 &
  elif command -v ffplay >/dev/null 2>&1; then ffplay -nodisp -autoexit -loglevel quiet "$MUSIC_TRACK" >/dev/null 2>&1 &
  elif command -v paplay >/dev/null 2>&1 && [[ -f "$MUSIC_TRACK" ]]; then paplay "$MUSIC_TRACK" >/dev/null 2>&1 &
  elif command -v aplay  >/dev/null 2>&1 && [[ -f "$MUSIC_TRACK" ]]; then aplay -q "$MUSIC_TRACK" >/dev/null 2>&1 &
  elif command -v afplay >/dev/null 2>&1 && [[ -f "$MUSIC_TRACK" ]]; then afplay "$MUSIC_TRACK" >/dev/null 2>&1 &
  elif command -v cmd.exe >/dev/null 2>&1; then cmd.exe /c start "" "$MUSIC_TRACK" >/dev/null 2>&1 || true
  elif command -v open >/dev/null 2>&1 && ! is_codespace; then open "$MUSIC_TRACK" >/dev/null 2>&1 || true
  elif command -v xdg-open >/dev/null 2>&1 && ! is_codespace; then xdg-open "$MUSIC_TRACK" >/dev/null 2>&1 || true
  else toast_warn "No local audio player here. Victory spirit still 100%!"
  fi
  return 0
}

# ============================ AI ENCOURAGEMENT FRIEND =========================

build_player_context() {
  local lvl rank recent top goals gadgets
  lvl=$(calc_level "$XP"); rank=$(calc_rank "$lvl")
  recent=$(tail -n 6 "$SESSIONS_DB" 2>/dev/null | tr '\n' ';' || true)
  top=$(get_top_topics_summary)
  goals=$(tail -n 6 "$AI_MEM_FILE" 2>/dev/null | tr '\n' ';' || true)
  gadgets=$(owned_gadgets_display)
  printf "FriendName=%s, Identity='I am someone who %s', Level=%d (%s), StarPoints=%d, Gadgets=[%s], CurrentStreak=%d (Best=%d), Freezes=%d, TotalSessions=%d, TotalMinutes=%d, CardsMastered=%d, WinsCleared=%d, CareBreaksTaken=%d, LastTopic='%s', LastCheckInNote='%s', FavoriteTopics=[%s], RecentSessionLog=[%s], PinnedPlansAndGoals=[%s]." \
    "$USERNAME" "$IDENTITY" "$lvl" "$rank" "$XP" "$gadgets" "$STREAK" "$BEST_STREAK" "$FREEZES" "$SESSIONS" \
    "$TOTAL_MINS" "$CARDS_MASTERED" "$WINS_CLEARED" "$BREAKS_TAKEN" "$LAST_TOPIC" "$LAST_MOOD" "$top" "$recent" "$goals"
}

json_escape() {
  local s="$1"
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\n'/\\n}"; s="${s//$'\r'/}"; s="${s//$'\t'/\\t}"
  printf '%s' "$s"
}

local_ai_fallback() {
  local p="${1,,}" lvl top
  lvl=$(calc_level "$XP"); top=$(get_top_topics_summary)
  if [[ "$p" == *"plan"* || "$p" == *"schedule"* || "$p" == *"next"* ]]; then
    printf "Hey %s! %d sessions, %d focused mins, a %d-day streak. Since you've been investing in [%s], commit to one 15-minute sprint next, and make an If-Then plan for when you'll start. Small consistency compounds!" \
      "$USERNAME" "$SESSIONS" "$TOTAL_MINS" "$STREAK" "$top"
  elif [[ "$p" == *"stuck"* || "$p" == *"tired"* || "$p" == *"stress"* || "$p" == *"overwhelm"* ]]; then
    printf "I'm right here with you, %s. You've done %d sessions and reached Level %d, which is real grit. Try a 2-minute care break first (water + stretch + eyes off-screen), then a 5-minute sprint on '%s'. If it's more than a rough study day, talking to someone you trust helps too." \
      "$USERNAME" "$SESSIONS" "$lvl" "$LAST_TOPIC"
  else
    printf "So proud of you, %s! %d sessions, %d mins, %d Star Points. Your last session on '%s' shows you keep showing up. That's exactly who you said you are: someone who %s. ★" \
      "$USERNAME" "$SESSIONS" "$TOTAL_MINS" "$XP" "$LAST_TOPIC" "$IDENTITY"
  fi
}

call_personal_ai() {
  local system_msg="$1" user_msg="$2" ctx payload resp content
  ctx=$(build_player_context)

  if ! command -v curl >/dev/null 2>&1; then local_ai_fallback "$user_msg"; return 0; fi
  if [[ -z "${AI_API_KEY:-}" && "$AI_BASE_URL" != *"localhost"* && "$AI_BASE_URL" != *"127.0.0.1"* ]]; then
    local_ai_fallback "$user_msg"; return 0
  fi

  system_msg="${system_msg} Never shame or guilt the user; encourage rest and healthy breaks. FullPlayerProfile: ${ctx}"
  if command -v jq >/dev/null 2>&1; then
    payload=$(jq -n --arg m "$AI_MODEL" --arg s "$system_msg" --arg u "$user_msg" \
      '{model:$m,temperature:0.85,messages:[{role:"system",content:$s},{role:"user",content:$u}]}')
  else
    payload=$(printf '{"model":"%s","temperature":0.85,"messages":[{"role":"system","content":"%s"},{"role":"user","content":"%s"}]}' \
      "$(json_escape "$AI_MODEL")" "$(json_escape "$system_msg")" "$(json_escape "$user_msg")")
  fi

  local auth_header=()
  if [[ -n "${AI_API_KEY:-}" ]]; then auth_header=(-H "Authorization: Bearer ${AI_API_KEY}"); fi

  resp=$(curl -sS --max-time 20 "${AI_BASE_URL%/}/chat/completions" \
    -H "Content-Type: application/json" \
    ${auth_header[@]+"${auth_header[@]}"} \
    -d "$payload" 2>/dev/null || true)

  if [[ -z "$resp" ]]; then local_ai_fallback "$user_msg"; return 0; fi

  if command -v jq >/dev/null 2>&1; then
    content=$(printf '%s' "$resp" | jq -r '.choices[0].message.content // empty' 2>/dev/null || true)
  else
    content=$(printf '%s' "$resp" | sed -n 's/.*"content"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 | sed 's/\\n/\n/g; s/\\"/"/g' || true)
  fi

  if [[ -n "$content" ]]; then printf '%s' "$content"; else local_ai_fallback "$user_msg"; fi
}

ai_session_debrief() {
  local mode_label="$1" topic_label="$2" note_label="$3" sys msg reply
  echo ""
  printf "${STAR_GOLD}${BOLD}💖 Your Encouragement Best Friend (${AI_PERSONA}):${RESET}\n"
  sys="You are the user's warm, loyal, uplifting personal encouragement best friend in a cozy Dream Land study game. Speak to them by name, reference specific saved profile details, celebrate effort, and suggest ONE gentle, joyful next step in under 85 words."
  msg="They just saved session #${SESSIONS}: '${mode_label}' on '${topic_label}' with reflection '${note_label}'. Cheer them on!"
  reply=$(call_personal_ai "$sys" "$msg")
  FRIEND_NOTE="$reply"; save_profile
  printf "${SKY_BLUE}  %s${RESET}\n" "$reply"
}

run_ai_mentor_chat() {
  local ai_act
  while true; do
    print_banner; render_hud
    printf "${BOLD}${KIRBY_PINK}💖 ENCOURAGEMENT BEST FRIEND${RESET} ${DIM}[Knows all %d saved sessions]${RESET}\n\n" "$SESSIONS"
    if [[ -s "$AI_MEM_FILE" ]]; then
      printf "${DIM}Pinned plans & commitments:${RESET}\n"
      tail -n 3 "$AI_MEM_FILE" | while IFS= read -r m; do printf "  ${STAR_GOLD}★ %s${RESET}\n" "$m"; done
      echo ""
    fi
    printf "  ${KIRBY_PINK}[1]${RESET} Heart-to-heart check-in (pep talk, advice, plan)\n"
    printf "  ${STAR_GOLD}[2]${RESET} Inhale a topic into 5 flashcards (+20 SP)\n"
    printf "  ${DREAM_MINT}[3]${RESET} Turn a big goal into 3 tiny wins\n"
    printf "  ${SKY_BLUE}[4]${RESET} Pin a commitment / If-Then plan\n"
    printf "  ${SOFT_GRAY}[b]${RESET} Back\n\n"
    read -rp "Choose, ${USERNAME}: " ai_act || return 0

    case "$ai_act" in
      1)
        local q_text sys ans
        read -rp "What's on your mind: " q_text || true
        if [[ -n "${q_text:-}" ]]; then
          toast_info "Your friend is reading your profile..."
          sys="You are the user's warm, supportive best friend. Persona: ${AI_PERSONA}. Use their real saved history to reinforce confidence and momentum."
          ans=$(call_personal_ai "$sys" "$q_text")
          echo ""; hr
          printf "${STAR_GOLD}${BOLD}Best Friend:${RESET}\n%s\n" "$ans"
          hr; pause_prompt
        fi ;;
      2)
        local f_topic sys raw clean_name target count=0 line
        read -rp "Topic for flashcards: " f_topic || true
        if [[ -n "${f_topic:-}" ]]; then
          toast_info "Absorbing '${f_topic}'..."
          sys="Output ONLY 5 lines formatted strictly as Question|Answer with no numbering, markdown, or extra text. Answers must be short (1-4 words) so they can be typed."
          raw=$(call_personal_ai "$sys" "Create 5 clear study flashcards for: ${f_topic}")
          clean_name="star_${f_topic//[^a-zA-Z0-9]/_}"; clean_name="${clean_name:0:32}"
          target="${DECKS_DIR}/${clean_name}.txt"
          : > "$target"
          while IFS= read -r line; do
            line="${line//[$'\r']/}"
            if [[ "$line" == *"|"* ]]; then printf '%s\n' "$line" >> "$target"; count=$(( count + 1 )); fi
          done <<< "$raw"
          if (( count > 0 )); then
            toast_success "Unlocked deck '${clean_name}' with ${count} cards!"
            award_xp 20
            record_session_to_profile "ai_deck" "$f_topic" 2 20 "Created ${count} AI flashcards"
          else
            toast_warn "No pipe-formatted cards came back; try again or check AI settings."
            rm -f "$target"
          fi
          pause_prompt
        fi ;;
      3)
        local b_topic sys raw added=0 line
        read -rp "Goal or topic to make effortless: " b_topic || true
        if [[ -n "${b_topic:-}" ]]; then
          toast_info "Breaking it into 3 tiny wins..."
          sys="Output ONLY 3 approachable 10-20 minute study tasks, one per line, no bullets or numbers."
          raw=$(call_personal_ai "$sys" "Give 3 bite-sized 10-20 minute study wins for: ${b_topic}")
          while IFS= read -r line; do
            line="${line//[$'\r']/}"
            if [[ -z "$line" ]]; then continue; fi
            printf "OPEN|%s\n" "$(clean "$line")" >> "$TASKS_FILE"; added=$(( added + 1 ))
          done <<< "$raw"
          toast_success "Added ${added} wins to your Joy Board!"
          pause_prompt
        fi ;;
      4)
        local mem_note
        read -rp "Commitment, exam date, or 'If X then I will Y': " mem_note || true
        if [[ -n "${mem_note:-}" ]]; then
          printf '%s (%s)\n' "$(clean "$mem_note")" "$(date +%Y-%m-%d)" >> "$AI_MEM_FILE"
          LAST_MOOD="$(clean "$mem_note")"; save_profile
          toast_success "Pinned! Your friend will hold it with joy."
          pause_prompt
        fi ;;
      b|B) break ;;
    esac
  done
}

# ============================== HUD & PROFILE =================================

render_hud() {
  local lvl rank xp_in_lvl
  roll_daily
  lvl=$(calc_level "$XP"); rank=$(calc_rank "$lvl"); xp_in_lvl=$(( XP % 100 ))

  hr
  printf " ${BOLD}${CLOUD_WHITE}Hero:${RESET}    ${KIRBY_PINK}%-14s${RESET} ${BOLD}${CLOUD_WHITE}Ability:${RESET} ${STAR_GOLD}%-18s${RESET} ${BOLD}${CLOUD_WHITE}Streak:${RESET} ${HOT_PINK}%d★ (Best:%d)${RESET}\n" \
    "$USERNAME" "$rank (Lv.$lvl)" "$STREAK" "$BEST_STREAK"
  printf " ${BOLD}${CLOUD_WHITE}Stars:${RESET}   "
  render_bar "$xp_in_lvl" 100 28
  printf " ${BOLD}%d/100${RESET} ${DIM}(Balance: %d SP | %dx Combo)${RESET}\n" "$xp_in_lvl" "$XP" "$COMBO"
  printf " ${BOLD}${CLOUD_WHITE}Gadgets:${RESET} %s\n" "$(owned_gadgets_display)"
  printf " ${BOLD}${CLOUD_WHITE}Daily:${RESET}   Focus %s  Cards %s  Care %s   %s\n" \
    "$(quest_fmt "$Q_MINS" 25 m)" "$(quest_fmt "$Q_CARDS" 10 "")" "$(quest_fmt "$Q_BREAKS" 2 "")" \
    "$( (( Q_CLAIMED == 1 )) && echo '🎁 chest opened' || echo '🎁 chest locked' )"
  if [[ -n "${HPENDING// /}" ]]; then
    local p out=""
    for p in $HPENDING; do out+="$(health_label "$p")  "; done
    printf " ${BOLD}${CLOUD_WHITE}Care:${RESET}    ${BERRY_RED}${BOLD}⏰ DUE NOW: %s${RESET}${DIM}(menu 5)${RESET}\n" "$out"
  elif (( HEALTH_ON == 1 )); then
    printf " ${BOLD}${CLOUD_WHITE}Care:${RESET}    ${DREAM_MINT}next break in ~%dm${RESET}\n" "$(health_next_min)"
  else
    printf " ${BOLD}${CLOUD_WHITE}Care:${RESET}    ${DIM}reminders off${RESET}\n"
  fi
  printf " ${BOLD}${CLOUD_WHITE}Profile:${RESET} %d sessions • %d mins • ${DREAM_MINT}%s${RESET}\n" "$SESSIONS" "$TOTAL_MINS" "$(get_milestone)"
  printf " ${BOLD}${CLOUD_WHITE}Trophies:${RESET}%s\n" "$(get_badges)"
  hr
}

hall_of_stars() {
  local f
  for f in "${DATA_DIR}"/*.env; do
    if [[ ! -e "$f" ]]; then continue; fi
    (
      # shellcheck disable=SC1090
      source "$f"
      printf '    %-14s Lv.%-3d %5d mins   %2d-day streak\n' "$(basename "$f" .env)" "$(( ${XP:-0} / 100 + 1 ))" "${TOTAL_MINS:-0}" "${STREAK:-0}"
    )
  done
}

view_personal_profile() {
  print_banner; render_hud
  printf "${BOLD}${KIRBY_PINK}🪪 HERO PROFILE & MEMORY BOOK (%s)${RESET}\n\n" "$USERNAME"
  printf "  ${BOLD}${CLOUD_WHITE}Lifetime Stats:${RESET}\n"
  printf "    • Sessions:        ${STAR_GOLD}%d${RESET}\n" "$SESSIONS"
  printf "    • Focused minutes: ${DREAM_MINT}%d${RESET}\n" "$TOTAL_MINS"
  printf "    • Cards mastered:  ${SKY_BLUE}%d${RESET}\n" "$CARDS_MASTERED"
  printf "    • Board wins:      ${HOT_PINK}%d${RESET}\n" "$WINS_CLEARED"
  printf "    • Care breaks:     ${DREAM_MINT}%d${RESET}\n" "$BREAKS_TAKEN"
  printf "    • Favorite topics: ${PEACH}%s${RESET}\n" "$(get_top_topics_summary)"
  printf "    • Latest check-in: ${DIM}\"%s\"${RESET}\n\n" "$LAST_MOOD"
  printf "  ${BOLD}${CLOUD_WHITE}Dream Garden (1 tree per finished sprint):${RESET}\n    %s\n\n" "$(render_garden)"
  printf "  ${BOLD}${CLOUD_WHITE}Latest Friend Note:${RESET}\n    ${SKY_BLUE}%s${RESET}\n\n" "$FRIEND_NOTE"
  if [[ -s "$REWARDS_FILE" ]]; then
    printf "  ${BOLD}${CLOUD_WHITE}Redeemed Rewards:${RESET}\n"
    tail -n 4 "$REWARDS_FILE" | while IFS= read -r rw; do printf "    ${STAR_GOLD}🎁 %s${RESET}\n" "$rw"; done
    echo ""
  fi
  printf "  ${BOLD}${CLOUD_WHITE}Recent Sessions:${RESET}\n"
  if [[ -s "$SESSIONS_DB" ]]; then
    tail -n 8 "$SESSIONS_DB" | while IFS='|' read -r ts mode topic mins sp note; do
      printf "    ${KIRBY_PINK}★${RESET} [%s] ${BOLD}%s${RESET} on '${STAR_GOLD}%s${RESET}' (%sm, +%s SP) — ${DIM}%s${RESET}\n" \
        "$ts" "$mode" "$topic" "$mins" "$sp" "$note"
    done
  else
    printf "    ${DIM}No sessions yet. Complete any sprint or drill to record your first memory!${RESET}\n"
  fi
  printf "\n  ${BOLD}${CLOUD_WHITE}Hall of Stars (profiles on this machine):${RESET}\n"
  hall_of_stars
  pause_prompt
}

show_why_it_works() {
  print_banner
  printf "\n${BOLD}${KIRBY_PINK}🧠 WHY DREAM QUEST WORKS (full transparency)${RESET}\n\n"
  cat <<'EOF'
  Techniques used, all aimed at YOUR goals, with nothing hidden:
   • Commitment & consistency  - you state a plan and seal it before each sprint.
   • Identity framing          - "I am someone who ..." shown on every screen.
   • Implementation intentions - "If X, then I will Y" plans (pinned for your AI friend).
   • Endowed progress          - new heroes start with a 20 SP head start.
   • Goal-gradient             - progress bars + "next milestone" countdowns.
   • Variable rewards          - Lucky Surge: +20 SP at 25% odds (50% with Clover). Disclosed.
   • Streaks + Freezes         - loss-aversion softened: freezes protect you, no punishment.
   • Spaced repetition         - Leitner boxes: 1, 3, 7, 14, 30, 60-day review gaps.
   • Daily quests + chest      - small finite goals (25 focus min, 10 cards, 2 care breaks).
   • Dream Garden              - Forest-style visible growth of every finished sprint.
   • Peak-end design           - celebration at the end + a friendly AI debrief.
   • Health nudges             - 20-20-20 eye breaks, movement, water (general habits).

  Deliberately left OUT (dark patterns): fake leaderboards or "top X%" claims,
  fake scarcity/countdowns, guilt-tripping, notification spam, streak punishment.
  Every reminder can be tuned or switched off in Care Center -> settings.

  Tip: these tools are most useful for tasks you ALREADY want to do. If something
  feels compulsive rather than helpful, turn it off. You're the one in charge.
EOF
  pause_prompt
}

# =============================== GAME MODES ===================================

run_focus_quest() {
  print_banner; render_hud
  printf "${BOLD}${KIRBY_PINK}⭐ WARP STAR FOCUS SPRINT${RESET} ${DIM}(commitment + implementation intention)${RESET}\n\n"
  local topic mins plan seal
  read -rp "Destination / Study Topic: " topic || true
  topic="$(clean "${topic:-Green Greens Flow}")"
  read -rp "Flight duration in minutes (e.g., 1, 10, 25): " mins || true
  if ! [[ "${mins:-}" =~ ^[0-9]+$ ]] || (( mins < 1 )); then
    toast_error "Pick any positive number of minutes. Even 1 minute counts!"
    pause_prompt; return 0
  fi
  read -rp "Optional If-Then plan for your NEXT session (e.g. 'If I finish lunch, then I open chapter 4'): " plan || true
  if [[ -n "${plan:-}" ]]; then
    printf 'IF-THEN: %s (%s)\n' "$(clean "$plan")" "$(date +%F)" >> "$AI_MEM_FILE"
    toast_success "Plan pinned. Specific plans make follow-through much likelier."
  fi
  read -rp "Press [Enter] to seal your commitment: " seal || true
  printf "\n${SKY_BLUE}Commitment sealed:${RESET} ${BOLD}${CLOUD_WHITE}%s${RESET} (%sm) — ${DIM}Ctrl+C to hop off (no penalty)${RESET}\n\n" "$topic" "$mins"

  if run_timer $(( mins * 60 )) "★" 1; then
    local earned=$(( (mins * 25 + 4) / 5 )) feel_note
    if (( earned < 10 )); then earned=10; fi
    SESSIONS=$(( SESSIONS + 1 )); TOTAL_MINS=$(( TOTAL_MINS + mins )); Q_MINS=$(( Q_MINS + mins )); TREES=$(( TREES + 1 ))
    update_streak
    celebrate_victory "WARP STAR FLIGHT #${SESSIONS} COMPLETE! YOU KEPT YOUR WORD, ${USERNAME^^}!"
    award_xp "$earned"
    printf "${DREAM_MINT}  🌳 A new tree grew in your Dream Garden: %s${RESET}\n" "$(render_garden)"
    check_daily_chest
    health_checkin
    read -rp "Quick 1-line check-in (how did it feel?): " feel_note || true
    feel_note="${feel_note:-Focused and proud!}"
    record_session_to_profile "warp_star" "$topic" "$mins" "$earned" "$feel_note"
    toast_info "Session #${SESSIONS} saved to ${USERNAME}'s profile!"
    ai_session_debrief "Warp Star Focus Sprint (${mins}m)" "$topic" "$feel_note"
    play_post_session_music
  else
    local done_mins=$(( TIMER_ELAPSED / 60 ))
    toast_info "You hopped off early. No penalty, and your streak is safe!"
    if (( done_mins >= 1 )); then
      TOTAL_MINS=$(( TOTAL_MINS + done_mins )); Q_MINS=$(( Q_MINS + done_mins ))
      record_session_to_profile "warp_star_partial" "$topic" "$done_mins" 0 "Partial flight"
      toast_success "${done_mins} focused minute(s) still count toward your totals."
    fi
    health_checkin
  fi
  pause_prompt
}

run_pomodoro_cycle() {
  print_banner; render_hud
  printf "${BOLD}${HOT_PINK}👑 CHAMPION SPRINT (25m flow + guided care break)${RESET}\n\n"
  local boss feel_note brk
  read -rp "Big goal / subject to shine on: " boss || true
  boss="$(clean "${boss:-Starlight Mastery}")"
  echo ""
  if run_timer $(( 25 * 60 )) "♥" 1; then
    SESSIONS=$(( SESSIONS + 1 )); TOTAL_MINS=$(( TOTAL_MINS + 25 )); Q_MINS=$(( Q_MINS + 25 )); TREES=$(( TREES + 1 ))
    update_streak
    celebrate_victory "STAGE CLEAR! SESSION #${SESSIONS} CONQUERED!"
    award_xp 150
    check_daily_chest
    read -rp "Quick 1-line win note: " feel_note || true
    feel_note="${feel_note:-Crushed a full 25m flow block!}"
    record_session_to_profile "champion_sprint" "$boss" 25 150 "$feel_note"
    toast_info "Champion session #${SESSIONS} saved!"
    ai_session_debrief "25-Minute Champion Sprint" "$boss" "$feel_note"
    play_post_session_music
    echo ""
    read -rp "Take your guided care break now (eyes + movement + water, ~2.5 min)? [Y/n] " brk || true
    if [[ "${brk,,}" != n* ]]; then run_break_routine; fi
  else
    toast_info "Hopped off early. No penalty!"
    local d=$(( TIMER_ELAPSED / 60 ))
    if (( d >= 1 )); then
      TOTAL_MINS=$(( TOTAL_MINS + d )); Q_MINS=$(( Q_MINS + d ))
      record_session_to_profile "champion_partial" "$boss" "$d" 0 "Partial sprint"
    fi
  fi
  pause_prompt
}

# ---- Spaced repetition (Leitner boxes) ----
card_key() { printf '%s' "$1" | cksum | awk '{print $1 "-" $2}'; }

srs_lookup() {
  local key="$1" line b d
  line=$(grep "^${key}|" "$SRS_DB" 2>/dev/null | head -n1 || true)
  if [[ -z "$line" ]]; then echo "0|0"; return 0; fi
  IFS='|' read -r _ b d <<< "$line"
  echo "${b}|${d}"
}

srs_save() {
  local tmp="${SRS_DB}.tmp"
  grep -v "^${1}|" "$SRS_DB" > "$tmp" 2>/dev/null || true
  printf '%s|%s|%s\n' "$1" "$2" "$3" >> "$tmp"
  mv "$tmp" "$SRS_DB"
}

build_card_queue() {
  local files=() f q a key info box due t deck
  t=$(today_n)
  if [[ "$1" == "ALL" ]]; then files=("${DECKS_DIR}"/*.txt); else files=("$1"); fi
  for f in "${files[@]}"; do
    if [[ ! -e "$f" ]]; then continue; fi
    deck=$(basename "$f" .txt)
    while IFS='|' read -r q a || [[ -n "$q" ]]; do
      if [[ -z "$q" || -z "$a" ]]; then continue; fi
      key=$(card_key "${deck}|${q}")
      info=$(srs_lookup "$key"); box=${info%%|*}; due=${info##*|}
      if (( box == 0 || due <= t )); then printf '%s|%s|%s\n' "$deck" "$q" "$a"; fi
    done < "$f"
  done
  return 0
}

drill_ask() {
  local q="$1" a="$2" ans ov
  printf "\n${SKY_BLUE}[Card %s/%s]${RESET} ${BOLD}%s${RESET}\n" "$3" "$4" "$q"
  read -rp "  Your answer (? to peek): " ans || true
  ans="$(trim "${ans:-}")"
  if [[ "${ans,,}" == "$(trim "${a,,}")" ]]; then
    DRILL_OK=1
  elif [[ "$ans" == "?" ]]; then
    DRILL_OK=0; toast_warn "Answer: ${a}"
  else
    printf "${PEACH}  Answer: %s${RESET}\n" "$a"
    read -rp "  Typed it differently but you were right? [y/N] " ov || true
    if [[ "${ov,,}" == y* ]]; then DRILL_OK=1; else DRILL_OK=0; fi
  fi
}

run_flashcard_drill() {
  print_banner; render_hud
  printf "${BOLD}${STAR_GOLD}💫 COPY ABILITY DRILL${RESET} ${DIM}(spaced repetition: only due + new cards, max 15)${RESET}\n\n"

  local decks=("${DECKS_DIR}"/*.txt)
  if [[ ! -e "${decks[0]}" ]]; then toast_warn "No decks found in ${DECKS_DIR}."; pause_prompt; return 0; fi

  printf "  ${KIRBY_PINK}0)${RESET} ALL decks (due cards)\n"
  local i=1 d
  for d in "${decks[@]}"; do printf "  ${KIRBY_PINK}%d)${RESET} %s\n" "$i" "$(basename "$d" .txt)"; i=$(( i + 1 )); done
  local d_idx target
  read -rp "Select deck number: " d_idx || true
  if ! [[ "${d_idx:-}" =~ ^[0-9]+$ ]] || (( d_idx < 0 || d_idx > ${#decks[@]} )); then
    toast_error "Invalid deck selection."; pause_prompt; return 0
  fi
  if (( d_idx == 0 )); then target="ALL"; else target="${decks[$((d_idx - 1))]}"; fi

  local queue=() line
  while IFS= read -r line; do
    if [[ -n "$line" ]]; then queue+=("$line"); fi
  done < <(build_card_queue "$target" | shuffle)

  if (( ${#queue[@]} == 0 )); then
    celebrate_victory "ALL CAUGHT UP!"
    toast_info "Nothing is due. The gaps between reviews are what build long-term memory."
    pause_prompt; return 0
  fi
  if (( ${#queue[@]} > 15 )); then queue=("${queue[@]:0:15}"); fi

  local total=${#queue[@]} score=0 idx=0 newly_mastered=0 retry=() t deck q a key info box nb
  t=$(today_n)
  for line in "${queue[@]}"; do
    idx=$(( idx + 1 ))
    IFS='|' read -r deck q a <<< "$line"
    drill_ask "$q" "$a" "$idx" "$total"
    key=$(card_key "${deck}|${q}"); info=$(srs_lookup "$key"); box=${info%%|*}
    if (( DRILL_OK == 1 )); then
      toast_success "Poyo!! (+15 SP) — $(random_micro_cheer)"
      score=$(( score + 1 )); nb=$(( box + 1 ))
      if (( nb > 6 )); then nb=6; fi
      if (( nb == 4 )); then newly_mastered=$(( newly_mastered + 1 )); fi
    else
      toast_error "Now it's locked in! (+5 Effort SP) Seen again below and tomorrow."
      add_xp_raw 5; nb=1; retry+=("$line")
    fi
    srs_save "$key" "$nb" "$(( t + SRS_INTERVALS[nb] ))"
  done

  if (( ${#retry[@]} > 0 )); then
    echo ""; toast_info "Quick retry round (retrieval right after feedback boosts memory)"
    local r=0
    for line in "${retry[@]}"; do
      r=$(( r + 1 )); IFS='|' read -r deck q a <<< "$line"
      drill_ask "$q" "$a" "$r" "${#retry[@]}"
    done
  fi

  local earned=$(( score * 15 )) est=$(( total / 3 + 1 ))
  echo ""
  celebrate_victory "DRILL COMPLETE! ${score}/${total} STARS CAUGHT!"
  SESSIONS=$(( SESSIONS + 1 )); CARDS_MASTERED=$(( CARDS_MASTERED + newly_mastered )); Q_CARDS=$(( Q_CARDS + total ))
  update_streak
  if (( earned > 0 )); then award_xp "$earned"; fi
  check_daily_chest
  health_checkin
  record_session_to_profile "copy_drill" "deck:$(basename "${target}" .txt)" "$est" "$(( earned + (total - score) * 5 ))" "Scored ${score}/${total}"
  toast_info "Drill session #${SESSIONS} saved!"
  ai_session_debrief "Copy Ability Drill (${score}/${total})" "$(basename "${target}" .txt)" "Reviewed ${total} cards"
  play_post_session_music
  pause_prompt
}

manage_quest_board() {
  local act
  while true; do
    print_banner; render_hud
    printf "${BOLD}${DREAM_MINT}🍅 MAXIM TOMATO JOY BOARD (small-win loop)${RESET}\n\n"
    if [[ ! -s "$TASKS_FILE" ]]; then
      printf "  ${DIM}Board is clear! Add a tiny win below to spark momentum.${RESET}\n"
    else
      local idx=1 status text
      while IFS='|' read -r status text || [[ -n "$text" ]]; do
        if [[ "$status" == "DONE" ]]; then
          printf "  ${SOFT_GRAY}%d) [★] %s${RESET}\n" "$idx" "$text"
        else
          printf "  ${KIRBY_PINK}%d)${RESET} [ ] %s ${STAR_GOLD}(+30 SP)${RESET}\n" "$idx" "$text"
        fi
        idx=$(( idx + 1 ))
      done < "$TASKS_FILE"
    fi
    echo ""
    printf "  ${BOLD}[a]${RESET} Add Win   ${BOLD}[c]${RESET} Celebrate Win   ${BOLD}[x]${RESET} Sweep Done   ${BOLD}[b]${RESET} Back\n"
    read -rp "Action: " act || return 0
    case "$act" in
      a|A)
        local desc
        read -rp "New bite-sized win: " desc || true
        if [[ -n "${desc:-}" ]]; then printf "OPEN|%s\n" "$(clean "$desc")" >> "$TASKS_FILE"; fi ;;
      c|C)
        local num line
        read -rp "Win number completed: " num || true
        if [[ "${num:-}" =~ ^[0-9]+$ ]] && (( num >= 1 )); then
          line=$(sed -n "${num}p" "$TASKS_FILE")
          if [[ "$line" == OPEN\|* ]]; then
            local task_text="${line#OPEN|}"
            sed -i.bak "${num}s/^OPEN|/DONE|/" "$TASKS_FILE" && rm -f "${TASKS_FILE}.bak"
            SESSIONS=$(( SESSIONS + 1 )); WINS_CLEARED=$(( WINS_CLEARED + 1 ))
            update_streak
            celebrate_victory "WIN UNLOCKED: ${task_text}!"
            award_xp 30
            record_session_to_profile "tomato_win" "$task_text" 5 30 "Completed board win"
            sleep 1
          fi
        fi ;;
      x|X)
        grep -v "^DONE|" "$TASKS_FILE" > "${TASKS_FILE}.tmp" || true
        mv "${TASKS_FILE}.tmp" "$TASKS_FILE" ;;
      b|B) break ;;
    esac
  done
}

settings_menu() {
  print_banner; render_hud
  printf "${BOLD}${KIRBY_PINK}⚙  SETTINGS, AI FRIEND & DECK STUDIO${RESET}\n\n"
  echo "  1) Switch / Create Hero Profile"
  echo "  2) Change Victory Dance Track"
  echo "  3) Craft a Custom Flashcard Deck"
  echo "  4) Configure AI Friend (API key, endpoint, model, persona)"
  echo "  5) Trigger Victory Dance & Music Now"
  echo "  6) Health Reminder Settings"
  echo "  7) Back"
  local s_choice
  read -rp "Choose [1-7]: " s_choice || return 0
  case "$s_choice" in
    1) save_profile; rm -f "$USER_FILE"; load_user_config; load_profile ;;
    2) rm -f "$MUSIC_CONFIG"; load_music_config ;;
    3)
      local dname target card_line
      read -rp "New deck name (no spaces): " dname || true
      dname="${dname//[^a-zA-Z0-9_-]/_}"
      if [[ -z "$dname" ]]; then return 0; fi
      target="${DECKS_DIR}/${dname}.txt"
      toast_info "Enter cards as Question|Answer (empty line to finish). Keep answers short!"
      while true; do
        read -rp "  Card: " card_line || break
        if [[ -z "$card_line" ]]; then break; fi
        if [[ "$card_line" == *"|"* ]]; then echo "$card_line" >> "$target"; else toast_warn "Needs a | between question and answer."; fi
      done
      toast_success "Saved deck to ${target}"; pause_prompt ;;
    4)
      echo ""
      local new_key new_url new_model new_persona
      read -rp "API Key [blank keeps current/env]: " new_key || true
      if [[ -n "${new_key:-}" ]]; then AI_API_KEY="$new_key"; fi
      read -rp "Base URL [${AI_BASE_URL}]: " new_url || true
      if [[ -n "${new_url:-}" ]]; then AI_BASE_URL="$new_url"; fi
      read -rp "Model [${AI_MODEL}]: " new_model || true
      if [[ -n "${new_model:-}" ]]; then AI_MODEL="$new_model"; fi
      read -rp "Friend Persona [${AI_PERSONA}]: " new_persona || true
      if [[ -n "${new_persona:-}" ]]; then AI_PERSONA="$new_persona"; fi
      save_ai_config
      toast_success "AI settings saved (file permissions: owner-only)!"; pause_prompt ;;
    5) celebrate_victory "INSTANT DOPAMINE BOOST!"; play_post_session_music; pause_prompt ;;
    6) health_settings; pause_prompt ;;
  esac
}

# ================================ MAIN LOOP ===================================

main() {
  init_storage
  load_user_config
  load_profile
  load_music_config
  load_ai_config
  load_health_config
  trap on_exit EXIT

  local choice rc before
  while true; do
    roll_daily
    health_tick silent
    print_banner; render_hud
    printf "  ${KIRBY_PINK}${BOLD}1)${RESET} ⭐ Warp Star Focus Sprint\n"
    printf "  ${HOT_PINK}${BOLD}2)${RESET} 👑 Champion Sprint (25m + care break)\n"
    printf "  ${STAR_GOLD}${BOLD}3)${RESET} 💫 Spaced-Repetition Flashcard Drill\n"
    printf "  ${DREAM_MINT}${BOLD}4)${RESET} 🍅 Maxim Tomato Joy Board (quick wins)\n"
    printf "  ${SKY_BLUE}${BOLD}5)${RESET} 💧 Care Center (eyes • movement • water)\n"
    printf "  ${STAR_GOLD}${BOLD}6)${RESET} 🛍  Gadget Shop & Reward Vault\n"
    printf "  ${PEACH}${BOLD}7)${RESET} 💖 Chat with Your Encouragement Friend\n"
    printf "  ${SKY_BLUE}${BOLD}8)${RESET} 🪪 Profile, Garden & Saved Sessions\n"
    printf "  ${SOFT_GRAY}${BOLD}9)${RESET} ⚙  Settings & Deck Studio\n"
    printf "  ${SOFT_GRAY}${BOLD}w)${RESET} 🧠 Why this works (transparency)\n"
    printf "  ${BERRY_RED}${BOLD}0)${RESET} 🌙 Cozy Rest (Quit)\n"
    hr

    choice=""
    while true; do
      rc=0
      read -t 20 -rp "Ready to shine, ${USERNAME}? [0-9/w]: " choice || rc=$?
      if (( rc == 0 )); then break; fi
      if (( rc > 128 )); then
        before="$HPENDING"; health_tick silent
        if [[ "$HPENDING" != "$before" ]]; then choice=""; break; fi
        printf "\r\033[K"
      else
        choice="0"; break
      fi
    done
    if [[ -z "$choice" ]]; then continue; fi

    case "$choice" in
      1) run_focus_quest ;;
      2) run_pomodoro_cycle ;;
      3) run_flashcard_drill ;;
      4) manage_quest_board ;;
      5) run_care_center ;;
      6) run_gadget_and_rewards_shop ;;
      7) run_ai_mentor_chat ;;
      8) view_personal_profile ;;
      9) settings_menu ;;
      w|W) show_why_it_works ;;
      0)
        save_profile
        echo ""
        toast_success "Poyo!! All ${SESSIONS} sessions are saved, ${USERNAME}! Your ${STREAK}-day streak is shining. Rest well! ✨"
        exit 0 ;;
      *) toast_error "Invalid option."; sleep 0.7 ;;
    esac
  done
}

main "$@"
