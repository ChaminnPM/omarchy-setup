#!/usr/bin/env bash
# configure-omarchy-pc — bootstrap idempotente para Omarchy, generico para cualquier hardware.
# Detecta GPU y monitores en cada ejecucion; no lleva nada hardcodeado.
set -euo pipefail

DO_UPDATE=1
DO_GAMING=1
CHECK=0
VERTICAL=""
SIDE="left"
ALIGN="center"
SCALE="1"
GDK="1"

usage() {
  cat <<EOF
Uso: setup.sh [flags]

Flags:
  --check              Solo verifica (sin updates, sin instalaciones, sin escribir)
  --no-update          Omite 'omarchy update -y'
  --no-gaming          Omite los paquetes de gaming
  --vertical <a,b>     Monitores en vertical (nombres, o 'none'); si no se pasa y hay
                       terminal, pregunta; sin terminal con 2 monitores, el secundario
  --side left|right    Lado del vertical respecto al principal (default: left)
  --align center|top   Alineacion vertical del rotado (default: center)
  --scale N            Escala de los monitores configurados (default: 1)
  --gdk-scale N        Valor de GDK_SCALE (default: 1)

Invocacion tipica (con sesion grafica abierta, desde terminal):
  bash <(curl -fsSL https://raw.githubusercontent.com/ChaminnPM/omarchy-setup/main/setup.sh)
EOF
  exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1; DO_UPDATE=0 ;;
    --no-update) DO_UPDATE=0 ;;
    --no-gaming) DO_GAMING=0 ;;
    --vertical) VERTICAL="${2:-}"; shift ;;
    --side) SIDE="${2:-}"; shift ;;
    --align) ALIGN="${2:-}"; shift ;;
    --scale) SCALE="${2:-}"; shift ;;
    --gdk-scale) GDK="${2:-}"; shift ;;
    -h|--help) usage 0 ;;
    *) echo "flag desconocida: $1" >&2; usage 1 ;;
  esac
  shift
done
[[ "$SIDE" =~ ^(left|right)$ ]] || { echo "--side debe ser left|right" >&2; exit 1; }
[[ "$ALIGN" =~ ^(center|top)$ ]] || { echo "--align debe ser center|top" >&2; exit 1; }

declare -a SUMMARY=()
FAILS=0
ok()   { SUMMARY+=("OK   $1 - $2"); }
bad()  { SUMMARY+=("FAIL $1 - $2"); FAILS=$((FAILS + 1)); }
skip() { SUMMARY+=("SKIP $1 - $2"); }
note() { SUMMARY+=("     $1"); }

# ---------------------------------------------------------------- python unico
# Subcomandos: plan (genera monitors.lua + expectativas), check (valida en vivo),
# list (nombres y resolucion nativa de cada monitor conectado).
PY="$(cat <<'PYEOF'
import argparse, json, subprocess, sys

def live():
    r = subprocess.run(["hyprctl", "monitors", "all", "-j"],
                       capture_output=True, text=True)
    if r.returncode != 0:
        return None
    return json.loads(r.stdout)

def mode_info(m):
    # availableModes: "2560x1440@165.00Hz" ... El primer modo es el nativo (EDID).
    modes = []
    for s in m["availableModes"]:
        res, _, rest = s.partition("@")
        w, h = res.split("x")
        modes.append((int(w), int(h), float(rest.removesuffix("Hz"))))
    nw, nh, _ = modes[0]
    best = max(r for w, h, r in modes if (w, h) == (nw, nh))
    return nw, nh, best

def logical(w, h, transform):
    return (h, w) if transform in (1, 3) else (w, h)

def cmd_list(_):
    for m in live():
        nw, nh, _ = mode_info(m)
        print(m["name"], nw, nh)

def cmd_plan(a):
    ms = live()
    if not ms:
        sys.exit("no hay sesion Hyprland (hyprctl fallo)")
    info = {}
    for m in ms:
        nw, nh, r = mode_info(m)
        info[m["name"]] = {"w": nw, "h": nh, "r": r, "t": int(m["transform"])}

    verticals = [] if a.vertical == "none" else \
        [v for v in a.vertical.split(",") if v in info]
    others = [n for n in info if n not in verticals]
    pool = others or list(info)
    primary = max(pool, key=lambda n: info[n]["w"] * info[n]["h"])
    verticals = [n for n in verticals if n != primary]
    extras = [n for n in info if n != primary and n not in verticals]

    pw, ph = logical(info[primary]["w"], info[primary]["h"], info[primary]["t"])
    pos = {}

    def place_verticals(x):
        for n in verticals:
            lw, lh = logical(info[n]["w"], info[n]["h"], 1)
            y = (ph - lh) // 2 if a.align == "center" else 0
            pos[n] = (x, y, 1)
            x += lw
        return x

    if a.side == "left":
        x = place_verticals(0)
        pos[primary] = (x, 0, info[primary]["t"])
        x += pw
    else:
        pos[primary] = (0, 0, info[primary]["t"])
        x = place_verticals(pw)
    for n in extras:  # sobrantes (3er monitor...) a la derecha del resto
        lw, lh = logical(info[n]["w"], info[n]["h"], info[n]["t"])
        pos[n] = (x, 0, info[n]["t"])
        x += lw

    scale = f"{a.scale:g}"
    lines = [
        "-- Generado por configure-omarchy-pc/setup.sh. No editar:",
        "-- se sobreescribe en cada ejecucion del bootstrap.",
        'hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })',
    ]
    for n in [primary] + verticals + extras:
        d = info[n]
        x, y, t = pos[n]
        lines.append(
            f'hl.monitor({{ output = "{n}", mode = "{d["w"]}x{d["h"]}@{d["r"]:g}", '
            f'position = "{x}x{y}", scale = {scale}, transform = {t} }})')
    lines.append(f'hl.env("GDK_SCALE", "{a.gdk}")')
    lines.append("")

    with open(a.lua, "w") as f:
        f.write("\n".join(lines))
    with open(a.expect, "w") as f:
        for n, (x, y, t) in pos.items():
            f.write(f"{n}|{info[n]['w']}|{info[n]['h']}|{info[n]['r']}|{t}\n")
    with open(a.primary, "w") as f:
        f.write(primary)
    print(f"  principal: {primary} {pw}x{ph}")
    for n in verticals:
        print(f"  vertical:  {n} -> {info[n]['h']}x{info[n]['w']} en {pos[n][0]}x{pos[n][1]}")
    for n in extras:
        print(f"  extra:     {n} en {pos[n][0]}x{pos[n][1]}")

def cmd_check(a):
    ms = {m["name"]: m for m in live()}
    failed = 0
    for line in open(a.expect):
        name, w, h, r, t = line.strip().split("|")
        w, h, r, t = int(w), int(h), float(r), int(t)
        m = ms.get(name)
        if not m:
            print(f"  FAIL {name}: no conectado")
            failed += 1
            continue
        live_r = float(m["refreshRate"])
        if int(m["width"]) != w or int(m["height"]) != h:
            print(f"  FAIL {name}: {m['width']}x{m['height']} (esperado {w}x{h})")
            failed += 1
        elif abs(live_r - r) > 1.0:
            print(f"  FAIL {name}: @{live_r:.2f} Hz (esperado @{r:g} Hz)")
            failed += 1
        elif int(m["transform"]) != t:
            print(f"  FAIL {name}: transform {m['transform']} (esperado {t})")
            failed += 1
        else:
            print(f"  OK   {name}: {w}x{h}@{r:g} transform={t}")
    sys.exit(1 if failed else 0)

p = argparse.ArgumentParser(prog="monitors")
sub = p.add_subparsers(dest="cmd", required=True)
pl = sub.add_parser("plan")
pl.add_argument("--vertical", default="none")
pl.add_argument("--side", default="left")
pl.add_argument("--align", default="center")
pl.add_argument("--scale", type=float, default=1)
pl.add_argument("--gdk", default="1")
pl.add_argument("--lua", required=True)
pl.add_argument("--expect", required=True)
pl.add_argument("--primary", required=True)
pl.set_defaults(func=cmd_plan)
ck = sub.add_parser("check")
ck.add_argument("expect")
ck.set_defaults(func=cmd_check)
li = sub.add_parser("list")
li.set_defaults(func=cmd_list)
args = p.parse_args()
args.func(args)
PYEOF
)"

# ------------------------------------------------------------------ fases
detect_gpus() {  # imprime nvidia/amd/intel, uno por linea
  lspci 2>/dev/null | grep -Ei 'VGA compatible|3D controller|Display controller' |
    awk '{ if ($0 ~ /NVIDIA/) print "nvidia"; else if ($0 ~ /AMD/) print "amd"; else if ($0 ~ /Intel/) print "intel" }' |
    sort -u
}

needs_reboot() {  # hay un kernel instalado distinto del que esta corriendo
  local running d
  running="$(uname -r)"
  for d in /usr/lib/modules/*; do
    [[ -e "$d" ]] || continue
    [[ "${d##*/}" == "$running" ]] || return 0
  done
  return 1
}

choose_vertical() {  # imprime lista csv de nombres verticales, o 'none'
  local -a mons=()
  mapfile -t mons < <(python3 -c "$PY" list)
  (( ${#mons[@]} <= 1 )) && { echo none; return; }
  local primary="" parea=-1 l n w h a
  for l in "${mons[@]}"; do
    read -r n w h <<<"$l"
    a=$((w * h))
    ((a > parea)) && { parea=$a; primary=$n; }
  done
  local -a others=()
  for l in "${mons[@]}"; do
    read -r n w h <<<"$l"
    [[ "$n" != "$primary" ]] && others+=("$n")
  done
  (( ${#others[@]} == 0 )) && { echo none; return; }

  local -a res=()
  if [[ -t 0 ]]; then
    local ans def="n"
    (( ${#mons[@]} == 2 )) && def="s"
    for n in "${others[@]}"; do
      if (( ${#mons[@]} == 2 )); then
        read -r -p "$n es el secundario - ponerlo vertical? [S/n] " ans
        ans="${ans:-s}"
      else
        read -r -p "$n - vertical? [s/N] " ans
        ans="${ans:-n}"
      fi
      [[ "$ans" =~ ^[sS] ]] && res+=("$n")
    done
  else
    # sin terminal: con exactamente 2 monitores, el secundario va vertical
    (( ${#mons[@]} == 2 )) && res=("${others[0]}")
  fi
  if (( ${#res[@]} == 0 )); then
    echo none
  else
    local IFS=,
    echo "${res[*]}"
  fi
}

phase_gpu_and_gaming() {
  local gpus
  gpus="$(detect_gpus || true)"
  if [[ -z "$gpus" ]]; then
    note "gpu: no se pudo detectar via lspci"
    gpus=""
  fi

  if grep -qx nvidia <<<"$gpus"; then
    if nvidia-smi >/dev/null 2>&1; then
      ok nvidia "driver activo ($(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1))"
    else
      bad nvidia "nvidia-smi fallo — driver roto"
    fi
    if command -v dkms >/dev/null; then
      if dkms status 2>/dev/null | grep '^nvidia/' | grep -qF "$(uname -r)"; then
        ok dkms "modulo nvidia compilado para $(uname -r)"
      else
        bad dkms "modulo nvidia NO compilado para $(uname -r) (reinstala nvidia-open-dkms o reinicia)"
      fi
    fi
  else
    skip nvidia "sin GPU NVIDIA en este equipo"
  fi

  if (( ! DO_GAMING )); then
    skip gaming "--no-gaming"
    return
  fi
  local pkgs=(steam gamemode mangohud gamescope lib32-gamemode lib32-mangohud xorg-xrandr)
  grep -qx nvidia <<<"$gpus" && pkgs+=(lib32-nvidia-utils)
  grep -qx amd     <<<"$gpus" && pkgs+=(vulkan-radeon lib32-vulkan-radeon)
  grep -qx intel   <<<"$gpus" && pkgs+=(vulkan-intel lib32-vulkan-intel)

  local -a install=() p
  for p in "${pkgs[@]}"; do
    if pacman -Si "$p" >/dev/null 2>&1; then
      install+=("$p")
    else
      note "gaming: '$p' no disponible en los repositorios (multilib habilitado?)"
    fi
  done
  (( ${#install[@]} == 0 )) && { skip gaming "nada que instalar"; return; }
  if (( CHECK )); then
    note "gaming: instalaria -> ${install[*]}"
    skip gaming "modo --check (sin instalar)"
    return
  fi
  if sudo pacman -S --needed --noconfirm "${install[@]}"; then
    ok gaming "instalados/verificados: ${install[*]}"
  else
    bad gaming "pacman fallo"
  fi
}

# Escribe/bloquea entre marcadores un fragmento de config en un lua del usuario.
# $1 archivo, $2 tag, $3 contenido (puede ser multilinea)
ensure_block() {
  local file="$1" tag="$2" content="$3"
  local begin="-- >>> configure-omarchy-pc: $tag"
  local end="-- <<< configure-omarchy-pc"
  local tmp
  tmp="$(mktemp)"
  if [[ -f "$file" ]]; then
    awk -v b="$begin" -v e="$end" '$0==b{s=1;next} $0==e{s=0;next} !s' "$file" >"$tmp"
  fi
  printf '%s\n%s\n%s\n' "$begin" "$content" "$end" >>"$tmp"
  if ! cmp -s "$tmp" "$file" 2>/dev/null; then
    mkdir -p "$(dirname "$file")"
    cat "$tmp" >"$file"
    ok "config $tag" "bloque escrito en ${file/#$HOME/\~}"
  fi
  rm -f "$tmp"
}

# Marca la salida principal como "primary" en XWayland: los juegos X11/Proton
# eligen la salida primaria (o la del origen 0,0) para sus resoluciones, y sin
# esto pueden tomar los datos del monitor vertical.
ensure_primary_x11() {
  local out="$1"
  if ! command -v xrandr >/dev/null 2>&1; then
    note "x11 primary: xrandr ausente (xorg-xrandr) — se omite"
    return
  fi
  ensure_block "$HOME/.config/hypr/autostart.lua" "primary-x11" \
    "o.launch_on_start(\"xrandr --output $out --primary\")"
  xrandr --display :0 --output "$out" --primary 2>/dev/null ||
    note "x11 primary: xrandr no pudo marcar $out ahora (se aplicara en el proximo inicio)"
}

# Steam abre fullscreen en la principal y los juegos siempre ahi: fullscreen =
# resolucion maxima del monitor principal. OJO: los matchers de Hyprland son
# RE2 FullMatch — sin .* no casan "Steam Big Picture Mode" ni "steam_app_123".
ensure_game_rules() {
  local primary="$1"
  local content
  content="$(cat <<EOF
-- Juegos/Steam en la pantalla principal, fullscreen (resolucion maxima).
o.window({ class = "steam", title = "(Steam|Steam Big Picture Mode)" }, { fullscreen = true, monitor = "$primary", idle_inhibit = "fullscreen" })
o.window({ class = "steam_app_.*" }, { float = true, monitor = "$primary", fullscreen = true, idle_inhibit = "fullscreen" })
o.window({ content = "game" }, { float = true, monitor = "$primary", fullscreen = true, idle_inhibit = "fullscreen" })
EOF
)"
  ensure_block "$HOME/.config/hypr/hyprland.lua" "game-rules" "$content"
}

phase_monitors() {
  if ! hyprctl monitors all -j >/dev/null 2>&1; then
    skip monitores "sin sesion Hyprland activa"
    return
  fi
  local tmp vert cfg
  tmp="$(mktemp -d)"
  vert="$VERTICAL"
  [[ -z "$vert" ]] && vert="$(choose_vertical)"
  echo "monitores: vertical=${vert} lado=${SIDE} alineacion=${ALIGN}"

  if ! python3 -c "$PY" plan --vertical "$vert" --side "$SIDE" --align "$ALIGN" \
      --scale "$SCALE" --gdk "$GDK" --lua "$tmp/monitors.lua" --expect "$tmp/expect" \
      --primary "$tmp/primary"; then
    bad monitores "no se pudo generar la configuracion"
    rm -rf "$tmp"
    return
  fi
  local primary
  primary="$(cat "$tmp/primary" 2>/dev/null || true)"

  cfg="$HOME/.config/hypr/monitors.lua"
  if (( CHECK )); then
    if [[ -f "$cfg" ]] && diff -q "$tmp/monitors.lua" "$cfg" >/dev/null; then
      ok monitores "monitors.lua coincide con lo que este equipo necesita"
    else
      bad monitores "monitors.lua desactualizado respecto a este hardware (ejecuta sin --check)"
    fi
    if python3 -c "$PY" check "$tmp/expect"; then
      ok "monitores vivo" "resoluciones/refresh/transform correctos"
    else
      bad "monitores vivo" "el estado en vivo no coincide"
    fi
    if [[ -n "$primary" ]] && xrandr --display :0 2>/dev/null | grep -q "^$primary connected primary"; then
      ok "x11 primary" "$primary marcada como primaria en XWayland"
    else
      bad "x11 primary" "la salida principal no esta marcada con xrandr --primary (ejecuta sin --check)"
    fi
    if [[ -n "$primary" ]] && grep -qF "monitor = \"$primary\"" "$HOME/.config/hypr/hyprland.lua" 2>/dev/null; then
      ok "reglas juegos" "bloque game-rules presente con $primary"
    else
      bad "reglas juegos" "bloque game-rules ausente o desactualizado (ejecuta sin --check)"
    fi
    rm -rf "$tmp"
    return
  fi

  mkdir -p "$(dirname "$cfg")"
  [[ -f "$cfg" && ! -f "$cfg.bak" ]] && cp -p "$cfg" "$cfg.bak"
  cp "$tmp/monitors.lua" "$cfg"
  if [[ -n "$primary" ]]; then
    ensure_primary_x11 "$primary"
    ensure_game_rules "$primary"
  fi
  hyprctl reload >/dev/null
  local err
  err="$(hyprctl configerrors 2>/dev/null || true)"
  local i ok_live=0
  for i in 1 2 3 4; do
    if python3 -c "$PY" check "$tmp/expect"; then ok_live=1; break; fi
    sleep 0.5
    hyprctl reload >/dev/null
  done
  if [[ -n "$err" ]]; then
    bad monitores "hyprctl configerrors: $err"
  fi
  if (( ok_live )); then
    ok monitores "aplicado y verificado en vivo"
  else
    bad monitores "validacion en vivo fallo — se restaura el respaldo"
    if [[ -f "$cfg.bak" ]]; then cp "$cfg.bak" "$cfg"; else rm -f "$cfg"; fi
    hyprctl reload >/dev/null || true
  fi
  rm -rf "$tmp"
}

# ------------------------------------------------------------------ main
if (( EUID == 0 )); then
  echo "Ejecutalo como usuario normal (usa 'bash <(curl ...)' y pedira sudo)" >&2
  exit 1
fi
if ! grep -q '^ID=omarchy' /etc/os-release; then
  echo "Esto no es Omarchy — este bootstrap solo aplica a Omarchy/Arch" >&2
  exit 1
fi
if (( ! CHECK )) && (( DO_UPDATE || DO_GAMING )); then
  sudo -v || { echo "sudo es necesario" >&2; exit 1; }
fi
if ! command -v python3 >/dev/null; then
  echo "python3 es necesario, instalando..." >&2
  sudo -v || { echo "sudo es necesario" >&2; exit 1; }
  sudo pacman -S --noconfirm python || { echo "no se pudo instalar python" >&2; exit 1; }
fi

if (( DO_UPDATE )); then
  if omarchy update -y; then
    ok update "omarchy update completado"
  else
    bad update "omarchy update fallo (revisa: omarchy update analyze logs)"
  fi
else
  skip update "--no-update o --check"
fi

phase_gpu_and_gaming
phase_monitors

if needs_reboot; then
  note "REINICIO NECESARIO (kernel/firmware actualizados)"
fi

echo
echo "=== Resumen ==="
printf '%s\n' "${SUMMARY[@]}"
if (( FAILS > 0 )); then
  echo
  echo "$FAILS fase(s) con fallo"
  exit 1
fi
