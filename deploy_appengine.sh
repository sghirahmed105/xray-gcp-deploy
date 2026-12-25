#!/usr/bin/env bash
# ============================================================================
# deploy_appengine.sh
#
# App Engine (Flexible) port of install.sh's Cloud Run deploy flow.
# Reuses the same protocol library (lib_protocols.sh) so link generation,
# protocol selection and config building stay IDENTICAL to the Cloud Run
# version's query-param order, fragment logic, etc. Only the *deployment
# mechanics* and *hostname resolution* differ from install.sh.
#
# Fixed in this revision (found during review):
#   - PRESET_MODE was never set, so select_protocol_interactive() crashed
#     with "unbound variable" under `set -u` (or silently always picked
#     VLESS without asking, had `-u` been off). Now set explicitly below.
#   - QUERY_PARAMS now matches install.sh's exact order:
#     type=ws&security=tls&path=...&sni=...&alpn=...&host=...
#   - CUSTOM_ID now mirrors install.sh: set to the region's friendly name,
#     so the client link fragment shows the region, same as Cloud Run.
#   - Link building now goes through generate_all_protocol_links() (the
#     same shared function install.sh uses) instead of a hand-rolled call.
# ============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib_protocols.sh"

# ========== COLORS (same as install.sh) ==========
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'
CYAN='\033[0;36m'; MAGENTA='\033[0;35m'; WHITE='\033[1;37m'; GRAY='\033[0;37m'
BOLD='\033[1m'; NC='\033[0m'; DIM='\033[2m'
BRIGHT_CYAN='\033[0;96m'; BRIGHT_GREEN='\033[0;92m'; BRIGHT_RED='\033[0;91m'
BRIGHT_MAGENTA='\033[0;95m'; BRIGHT_WHITE='\033[0;97m'; BRIGHT_YELLOW='\033[0;93m'
BRIGHT_BLUE='\033[0;94m'
# Every color var lib_protocols.sh's functions reference must exist here
# (confirmed by grepping lib_protocols.sh for ${...} color tokens), since
# this script, unlike install.sh, doesn't define the full palette.

print_info()    { echo -e "${BLUE}ℹ${NC}  $1"; }
print_success() { echo -e "${GREEN}✔${NC}  $1"; }
print_error()   { echo -e "${RED}✘${NC}  $1"; }
print_section() { echo -e "\n${BOLD}${CYAN}── $1 ──${NC}\n"; }

# ========== REQUIRED GCP APIs (App Engine instead of Cloud Run) ==========
REQUIRED_APIS=(
  "appengine.googleapis.com|App Engine Admin"
  "cloudbuild.googleapis.com|Cloud Build"
)

enable_apis() {
  print_section "Enabling required APIs"
  for entry in "${REQUIRED_APIS[@]}"; do
    api="${entry%%|*}"
    label="${entry##*|}"
    print_info "Checking ${label} (${api})..."
    gcloud services enable "$api" --project="$PROJECT_ID" --quiet
  done
  print_success "APIs ready"
}

# ========== ONE-TIME APP ENGINE REGION SETUP ==========
# App Engine locations (a smaller, fixed list vs Cloud Run's region list).
# Friendly names reuse get_region_name() from lib_protocols.sh where it
# has an entry; falls back to the raw location id otherwise.
APPENGINE_LOCATIONS=(
  us-central
  us-east1
  us-east4
  us-west2
  us-west3
  us-west4
  northamerica-northeast1
  southamerica-east1
  europe-west
  europe-west2
  europe-west3
  europe-west6
  asia-northeast1
  asia-northeast2
  asia-northeast3
  asia-south1
  asia-southeast2
  australia-southeast1
)

# Friendly names keyed by the ACTUAL App Engine location ids above.
# install.sh's REGION_NAMES map is keyed by Cloud Run region ids
# (europe-west1, us-central1...) which are NOT the same strings as App
# Engine's location ids (europe-west, us-central...), so that map can't
# be reused here -- it was never sourced by this script anyway, since
# get_region_name()/REGION_NAMES live only in install.sh, not in
# lib_protocols.sh. This is a self-contained equivalent for App Engine.
declare -A APPENGINE_REGION_NAMES=(
  [us-central]="US_🇺🇸"
  [us-east1]="US_e1_🇺🇸"
  [us-east4]="US_e4_🇺🇸"
  [us-west2]="US_w2_🇺🇸"
  [us-west3]="US_w3_🇺🇸"
  [us-west4]="US_w4_🇺🇸"
  [northamerica-northeast1]="Canada_🇨🇦"
  [southamerica-east1]="Brazil_🇧🇷"
  [europe-west]="Belgium_🇧🇪"
  [europe-west2]="UK_🇬🇧"
  [europe-west3]="Germany_🇩🇪"
  [europe-west6]="Switzerland_🇨🇭"
  [asia-northeast1]="Japan1_🇯🇵"
  [asia-northeast2]="Japan2_🇯🇵"
  [asia-northeast3]="South_Korea_🇰🇷"
  [asia-south1]="India_🇮🇳"
  [asia-southeast2]="Indonesia_🇮🇩"
  [australia-southeast1]="Australia_🇦🇺"
)

get_appengine_region_name() {
  local loc="$1"
  if [[ -v APPENGINE_REGION_NAMES[$loc] ]]; then
    echo "${APPENGINE_REGION_NAMES[$loc]}"
  else
    echo "$loc"
  fi
}

ensure_app_engine_exists() {
  print_section "App Engine Application"

  APP_LOCATION="$(gcloud app describe --project="$PROJECT_ID" \
                  --format="value(locationId)" 2>/dev/null || true)"

  if [ -n "$APP_LOCATION" ]; then
    print_success "App Engine already exists in this project — region: ${BOLD}${APP_LOCATION}${NC}"
    print_info "The region is permanent for this project and cannot be changed."
    return 0
  fi

  print_error "No App Engine app exists yet in project '${PROJECT_ID}'."
  echo ""
  echo "🌍 Choose the App Engine location (this choice is PERMANENT for this project):"
  echo ""
  local i=1
  for loc in "${APPENGINE_LOCATIONS[@]}"; do
    printf "%2d) %s\n" "$i" "$loc"
    ((i++))
  done
  echo ""

  local choice=""
  while [ -z "${choice:-}" ]; do
    read -rp "$(echo -e "${BOLD}Select location [1-${#APPENGINE_LOCATIONS[@]}]: ${NC}")" choice
  done
  local idx=$((choice - 1))
  APP_LOCATION="${APPENGINE_LOCATIONS[$idx]}"

  print_info "Creating App Engine app in ${APP_LOCATION} (one-time, irreversible)..."
  gcloud app create --project="$PROJECT_ID" --region="$APP_LOCATION"
  print_success "App Engine app created"
}

# ========== PROJECT SELECTION ==========
select_project() {
  print_section "Google Cloud Project"
  PROJECT_ID="$(gcloud config get-value project 2>/dev/null || true)"
  if [ -z "$PROJECT_ID" ] || [ "$PROJECT_ID" = "(unset)" ]; then
    while [ -z "${PROJECT_ID:-}" ]; do
      read -rp "$(echo -e "${BOLD}GCP Project ID: ${NC}")" PROJECT_ID
    done
    gcloud config set project "$PROJECT_ID"
  else
    print_info "Using active project: ${BOLD}${PROJECT_ID}${NC}"
    read -rp "$(echo -e "Use a different project instead? [y/N]: ")" change
    if [[ "$change" =~ ^[Yy]$ ]]; then
      read -rp "$(echo -e "${BOLD}GCP Project ID: ${NC}")" PROJECT_ID
      gcloud config set project "$PROJECT_ID"
    fi
  fi
}

# ========== PROTOCOL / WS PATH / SNI / ALPN (custom mode, like install.sh) ==========
collect_protocol_settings() {
  # install.sh gates its interactive prompts behind PRESET_MODE="custom".
  # deploy_appengine.sh only offers the custom flow, so we set it explicitly
  # -- this was MISSING before and caused select_protocol_interactive() to
  # crash with "unbound variable" under set -u.
  PRESET_MODE="custom"

  select_protocol_interactive || exit 1

  while [ -z "${WSPATH:-}" ]; do
    read -rp "$(echo -e "${BOLD}📡 WebSocket Path${NC} (default: /ws): ")" WSPATH
    WSPATH="${WSPATH:-/ws}"
  done

  print_section "Advanced Settings (optional, press Enter to skip)"
  echo -e "  ${BOLD}1${NC} yt3.ggpht.com    (YouTube CDN - Recommended)"
  echo -e "  ${BOLD}2${NC} www.google.com   (Google CDN)"
  echo -e "  ${BOLD}3${NC} m.youtube.com    (YouTube Direct)"
  echo -e "  ${BOLD}4${NC} ${GRAY}(Leave blank)${NC}     No SNI"
  read -rp "$(echo -e "${BOLD}Select SNI [1-4, default 4]: ${NC}")" SNI_CHOICE
  case "${SNI_CHOICE:-4}" in
    1) SNI="yt3.ggpht.com" ;;
    2) SNI="www.google.com" ;;
    3) SNI="m.youtube.com" ;;
    4) SNI="" ;;
    *) SNI="$SNI_CHOICE" ;;
  esac

  echo ""
  echo -e "  ${BOLD}1${NC} default          (h2, http/1.1)"
  echo -e "  ${BOLD}2${NC} h2,http/1.1      (HTTP/2 Priority)"
  echo -e "  ${BOLD}3${NC} h2               (HTTP/2 Only)"
  echo -e "  ${BOLD}4${NC} http/1.1         (HTTP/1.1 Only)"
  read -rp "$(echo -e "${BOLD}Select ALPN [1-4, default 1]: ${NC}")" ALPN_CHOICE
  case "${ALPN_CHOICE:-1}" in
    1) ALPN="default" ;;
    2) ALPN="h2,http/1.1" ;;
    3) ALPN="h2" ;;
    4) ALPN="http/1.1" ;;
    *) ALPN="$ALPN_CHOICE" ;;
  esac

  NETWORK="ws"
  NETWORK_DISPLAY="WebSocket"
  UUID="${UUID:-$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen)}"
  SPEED_LIMIT="${SPEED_LIMIT:-0}"
  SERVICE="${SERVICE:-xray-appengine}"
}

# ========== GENERATE app.yaml ==========
write_app_yaml() {
  cat > "${SCRIPT_DIR}/app.yaml" <<EOF
runtime: custom
env: flex

manual_scaling:
  instances: 1

resources:
  cpu: 1
  memory_gb: 1
  disk_size_gb: 10

network:
  session_affinity: true

env_variables:
  PROTO: "${PROTO}"
  USER_ID: "${UUID}"
  WS_PATH: "${WSPATH}"
  NETWORK: "${NETWORK}"
  SPEED_LIMIT: "${SPEED_LIMIT}"
  HOST: "${HOST_PLACEHOLDER}"
  WEBHOOK_PORT: "8081"
EOF
}

# ========== DEPLOY ==========
deploy_appengine() {
  (cd "$SCRIPT_DIR" && gcloud app deploy --project="$PROJECT_ID" --quiet)
}

# ========== RESOLVE REAL HOSTNAME ==========
# Never guess the REGION_ID code (uc, ew, an...) -- Google documents it as
# an opaque code NOT derivable from the region name. Ask gcloud instead.
resolve_hostname() {
  REAL_HOST="$(gcloud app describe --project="$PROJECT_ID" \
               --format="value(defaultHostname)")"
  if [ -z "$REAL_HOST" ]; then
    print_error "Could not resolve the App Engine hostname."
    exit 1
  fi
}

# ========== MAIN FLOW ==========
main() {
  select_project
  enable_apis
  ensure_app_engine_exists
  collect_protocol_settings

  print_section "Deploying to App Engine"

  # First pass: deploy with a placeholder HOST so the service exists and
  # App Engine's real hostname can then be queried.
  HOST_PLACEHOLDER="localhost"
  write_app_yaml
  print_info "First deploy (provisioning)..."
  deploy_appengine

  # Now that the app exists, get its REAL hostname (REGION_ID included)
  # and redeploy with the correct HOST so the WebSocket Host header and
  # the client link match. install.sh can compute this analytically for
  # Cloud Run (service-projectnumber.region.run.app is predictable); App
  # Engine's REGION_ID code is not predictable, so we look it up instead.
  resolve_hostname
  HOST="$REAL_HOST"
  HOST_PLACEHOLDER="$REAL_HOST"
  write_app_yaml
  print_info "Second deploy (correct HOST=${HOST})..."
  deploy_appengine
  print_success "Deployed"

  # ---- Build the client link using the SAME logic/order as install.sh ----
  # QUERY_PARAMS order matches install.sh exactly:
  #   type=ws&security=tls&path=...&sni=...&alpn=...&host=...
  QUERY_PARAMS="type=ws&security=tls&path=${WSPATH}"
  if [ -n "${SNI}" ]; then
    QUERY_PARAMS="${QUERY_PARAMS}&sni=${SNI}"
  fi
  if [ -n "${ALPN}" ]; then
    QUERY_PARAMS="${QUERY_PARAMS}&alpn=${ALPN}"
  fi
  QUERY_PARAMS="${QUERY_PARAMS}&host=${HOST}"

  # CUSTOM_ID mirrors install.sh: the fragment shows the region's friendly
  # name (falls back to the raw location id if not in our map above).
  CUSTOM_ID="$(get_appengine_region_name "$APP_LOCATION")"

  # No alternate/short-URL host exists for App Engine the way Cloud Run's
  # "run.app" short form does, so ALT_HOST = HOST skips that branch inside
  # generate_all_protocol_links().
  ALT_HOST="$HOST"
  REGION="$APP_LOCATION"

  generate_all_protocol_links

  echo ""
  build_config_text

  echo ""
  print_info "Region is locked in for this project: run 'gcloud app describe' anytime to confirm it."
  print_info "To deploy to a DIFFERENT country, repeat this whole script against a NEW GCP project."
}

main "$@"
