# shellcheck shell=bash
# Sourced by bin/local-dsh, install.sh and uninstall.sh. Bash only.
# Machine-specific values live in $LOCAL_DSH_HOME/config.env (written by install.sh, never in Git).
LOCAL_DSH_REPO=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)
# The installed command wrappers set LOCAL_DSH_HOME, so several installs never share configuration.
LOCAL_DSH_HOME=${LOCAL_DSH_HOME:-$HOME/.local/share/local-dsh}
LOCAL_DSH_HOME=${LOCAL_DSH_HOME%/}
CONFIG=$LOCAL_DSH_HOME/config.env
# shellcheck disable=SC2034  # used by the scripts that source this file
RUN=$LOCAL_DSH_HOME/run
# shellcheck disable=SC2034
LOGS=$LOCAL_DSH_HOME/logs
# shellcheck source=../versions.env
. "$LOCAL_DSH_REPO/versions.env"

say() { printf '[local-dsh %s] %s\n' "$(date +%T)" "$*" >&2; }
warn() { say "WARNING: $*"; }
die() { say "ERROR: $*"; exit 1; }
[ -n "$LOCAL_DSH_HOME" ] || die "LOCAL_DSH_HOME must be a dedicated directory, not /"

source_config() {  # export every key of config.env
  set -a
  # shellcheck disable=SC1090
  . "$CONFIG"
  set +a
}
load_config() {
  [ -f "$CONFIG" ] || die "not installed (no $CONFIG). Run: $LOCAL_DSH_REPO/install.sh"
  source_config
  select_model
  export DSH_HOME DSH_TELEMETRY_DISABLED=1 LOCAL_DSH_KEY=local-placeholder-not-a-secret
  PATH=$NODE_DIR:$PATH
}

# catalog <model-id> <kind>: print matching catalog lines (tab-separated), without the kind/id columns
catalog() { awk -F'\t' -v k="$2" -v id="$1" '$1==k && $2==id {sub(/^[^\t]*\t[^\t]*\t/, ""); print}' "$LOCAL_DSH_REPO/models/catalog.tsv"; }
catalog_ids() { awk -F'\t' '$1=="model" {print $2}' "$LOCAL_DSH_REPO/models/catalog.tsv"; }

# Installed models: state/models.tsv holds "<id> TAB <dir>" for every model fetch-model.sh verified (last line wins).
MODELS_TSV=$LOCAL_DSH_HOME/state/models.tsv
model_dir() { awk -F'\t' -v id="$1" '$1==id {d=$2} END {print d}' "$MODELS_TSV" 2>/dev/null; }
installed_models() { { [ -n "${MODEL_DEFAULT:-${MODEL_ID:-}}" ] && echo "${MODEL_DEFAULT:-$MODEL_ID}"; cut -f1 "$MODELS_TSV" 2>/dev/null; } | awk '!seen[$0]++' | paste -sd' '; }

# select_model: the model for this run is LOCAL_DSH_MODEL, default MODEL_ID from config.env. The configured model
# keeps its config.env values; another installed model gets its path and VRAM need from the catalog. CHAT_TEMPLATE is
# the generated llama.cpp template for models with a catalog `template` row, else empty (template inside the GGUF).
select_model() {
  local id=${LOCAL_DSH_MODEL:-$MODEL_ID} dir first vram
  MODEL_DEFAULT=$MODEL_ID
  if [ "$id" != "$MODEL_ID" ]; then
    IFS=$'\t' read -r _ _ _ first vram _ < <(catalog "$id" model) || die "unknown model '$id' (installed: $(installed_models))"
    dir=$(model_dir "$id")
    [ -n "$dir" ] || die "model $id is not installed here (installed: $(installed_models)); add it with: $LOCAL_DSH_REPO/install.sh --model $id (this also makes it the default)"
    MODEL_ID=$id MODEL_DIR=$dir MODEL_PATH=$dir/$first MIN_VRAM_GB=$vram
  fi
  CHAT_TEMPLATE=
  [ -n "$(catalog "$MODEL_ID" template)" ] && CHAT_TEMPLATE=$LOCAL_DSH_HOME/state/templates/$MODEL_ID.jinja
  export MODEL_ID MODEL_DIR MODEL_PATH MIN_VRAM_GB CHAT_TEMPLATE
}

version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -1)" = "$2" ]; }
