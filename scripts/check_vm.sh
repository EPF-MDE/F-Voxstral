#!/usr/bin/env bash
# Read-only preflight of a shared GPU VM: changes nothing, needs no sudo.
# Tells whether setup_vm.sh is needed and what to put in .env.
#   ./scripts/check_vm.sh
set -uo pipefail

ok()   { printf '  \033[1;32m✔\033[0m %s\n' "$*"; }
warn() { printf '  \033[1;33m!\033[0m %s\n' "$*"; WARN=$((WARN+1)); }
bad()  { printf '  \033[1;31m✘\033[0m %s\n' "$*"; BAD=$((BAD+1)); }
section() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
WARN=0; BAD=0; NEED_SETUP=0

section "System"
. /etc/os-release 2>/dev/null && echo "  $PRETTY_NAME, kernel $(uname -r)"
case "${VERSION_ID:-}" in 22.04|24.04) ok "Supported Ubuntu version" ;; *) warn "Not Ubuntu 22.04/24.04: setup_vm.sh is untested here" ;; esac
free -h | awk '/^Mem:/{print "  RAM: "$2" total, "$7" available"}'
if sudo -n true 2>/dev/null; then ok "Passwordless sudo available"
elif id -nG | grep -qw sudo; then ok "In the sudo group (password needed)"
else warn "No sudo: if something is missing below, ask the VM admin to run setup_vm.sh"; fi

section "NVIDIA driver and GPUs"
if ! command -v nvidia-smi >/dev/null; then
  bad "nvidia-smi not found: no NVIDIA driver (sudo ubuntu-drivers install, or ask the admin)"
elif ! smi_err=$(nvidia-smi -L 2>&1); then
  echo "$smi_err" | sed 's/^/  /'
  if grep -q 'version mismatch' <<<"$smi_err"; then
    loaded=$(grep -oP 'Kernel Module\s+\K[0-9.]+' /proc/driver/nvidia/version 2>/dev/null || echo "?")
    lib=$(grep -oP 'NVML library version:\s*\K[0-9.]+' <<<"$smi_err" || echo "?")
    bad "Driver/library mismatch: kernel module $loaded loaded, user-space libraries $lib installed"
    echo "    The driver was upgraded without a reboot. The GPU is unusable until the VM"
    echo "    is rebooted (or the nvidia kernel modules are reloaded): ask the VM admin."
  else
    bad "nvidia-smi fails: the GPU is unusable, ask the VM admin"
  fi
else
  driver=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)
  cuda=$(nvidia-smi | grep -oP 'CUDA Version:\s*\K[0-9.]+' || echo "?")
  echo "  Driver $driver, max CUDA $cuda"
  # vllm/vllm-openai v0.10.x is built on CUDA 12.8
  if awk -v c="$cuda" 'BEGIN{exit !(c+0 >= 12.8)}'; then ok "Driver recent enough for the vLLM image (CUDA 12.8)"
  else warn "Driver supports CUDA $cuda < 12.8: the vLLM v0.10 image may refuse to start (driver >= 570 recommended)"; fi
  echo
  nvidia-smi --query-gpu=index,name,compute_cap,memory.total,memory.used,memory.free,utilization.gpu --format=csv \
    | sed 's/^/  /'
  echo
  while IFS=, read -r idx name cap total free; do
    name=$(echo "$name" | xargs); cap=$(echo "$cap" | xargs)
    # ~9.5 GB weights + ~2.5 GB KV cache/activations
    util=$(awk -v t="$total" 'BEGIN{u=12000/t; if(u<0.15)u=0.15; printf "%.2f", u}')
    need=$(awk -v t="$total" -v u="$util" 'BEGIN{printf "%d", t*u}')
    line="GPU $idx ($name): GPU_MEM_UTIL≈$util → ~${need} MiB needed, ${free} MiB free"
    if awk -v u="$util" 'BEGIN{exit !(u>0.9)}'; then bad "$line: card too small for Voxtral Mini"
    elif (( free < need )); then warn "$line: not enough free memory right now (other users?)"
    else ok "$line"; fi
    if awk -v c="$cap" 'BEGIN{exit !(c+0 < 8.0)}'; then
      warn "GPU $idx compute capability $cap has no bf16: set VLLM_EXTRA_ARGS=\"--dtype half\""
    fi
  done < <(nvidia-smi --query-gpu=index,name,compute_cap,memory.total,memory.free --format=csv,noheader,nounits)
  echo
  procs=$(nvidia-smi --query-compute-apps=gpu_uuid,pid,used_memory --format=csv,noheader 2>/dev/null)
  if [[ -n "$procs" ]]; then echo "  Processes already on the GPU(s):"; echo "$procs" | sed 's/^/    /'
  else ok "No process currently on the GPU(s)"; fi
fi

section "Docker"
if ! command -v docker >/dev/null; then
  bad "Docker not installed"; NEED_SETUP=1
else
  echo "  $(docker --version)"
  if docker compose version >/dev/null 2>&1; then ok "$(docker compose version)"
  else bad "Docker Compose v2 plugin missing"; NEED_SETUP=1; fi
  if docker info >/dev/null 2>&1; then
    ok "docker works without sudo"
    DOCKER=(docker)
  else
    warn "docker needs sudo for $USER (not in the 'docker' group, or 'newgrp docker' not done yet)"
    DOCKER=(sudo -n docker)
  fi
  if info=$("${DOCKER[@]}" info 2>/dev/null); then
    if grep -qi 'Runtimes:.*nvidia' <<<"$info"; then ok "NVIDIA runtime registered in Docker"
    else bad "NVIDIA runtime not registered in Docker"; NEED_SETUP=1; fi
    root=$(grep -oP 'Docker Root Dir:\s*\K\S+' <<<"$info")
    avail=$(df -BG --output=avail "$root" 2>/dev/null | tail -1 | tr -dc '0-9')
    if [[ -n "$avail" ]]; then
      if (( avail >= 20 )); then ok "Disk: ${avail} GB free on $root"
      else bad "Disk: only ${avail} GB free on $root (≈20 GB needed: vLLM image + 9 GB of weights)"; fi
    fi
    vols=$("${DOCKER[@]}" volume ls -q 2>/dev/null | grep voxtral || true)
    [[ -n "$vols" ]] && echo "  Existing project volumes (weights may already be cached): $vols"
    running=$("${DOCKER[@]}" ps --format '{{.Names}}' 2>/dev/null | wc -l)
    (( running > 0 )) && warn "$running container(s) already running: restarting Docker would stop them"
  fi
fi
if command -v nvidia-ctk >/dev/null; then ok "NVIDIA Container Toolkit: $(nvidia-ctk --version | head -1)"
else bad "NVIDIA Container Toolkit missing"; NEED_SETUP=1; fi

section "Ports (.env defaults)"
[[ -f .env ]] && { set -a; . ./.env; set +a; }
for p in "${APP_PORT:-8080}" "${VLLM_PORT:-8000}"; do
  if ss -ltnH "( sport = :$p )" 2>/dev/null | grep -q .; then bad "Port $p already in use: change it in .env"
  else ok "Port $p free"; fi
done

section "Verdict"
if (( NEED_SETUP )); then echo "  → Run ./scripts/setup_vm.sh (needs sudo), then rerun this check."
elif (( BAD )); then echo "  → Fix the ✘ items above before deploying."
else echo "  → Ready: ./scripts/deploy.sh gpu sample.wav"; fi
echo "  ($BAD blocking, $WARN warning(s))"
exit $(( BAD > 0 ))
