# configure-omarchy-pc

Bootstrap de una sola línea para Omarchy. Detecta tu hardware (GPU y monitores)
en cada ejecución y deja el sistema actualizado, con gaming listo y los
monitores en su resolución/refresh máximos. Genérico: funciona en esta máquina,
en otra con AMD/Intel o en un portátil con una sola pantalla.

## Uso

Con la sesión gráfica abierta (necesita Hyprland activo para la fase de monitores):

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/ChaminnPM/omarchy-setup/main/setup.sh)
```

`bash <(curl ...)` en vez de `curl | bash` para que stdin quede libre y el
`sudo` pueda pedir contraseña y los prompts funcionen.

Verificación sin tocar nada:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/ChaminnPM/omarchy-setup/main/setup.sh) --check
```

## Qué hace

| Fase | Acción |
|---|---|
| preflight | comprueba Omarchy, pide sudo, asegura python3 |
| update | `omarchy update -y` (snapshot btrfs + pacman + AUR) |
| nvidia | solo si hay GPU NVIDIA: `nvidia-smi`, módulo dkms contra el kernel en uso |
| gaming | `steam gamemode mangohud gamescope lib32-*` + Vulkan según GPU detectada, con `--needed` (idempotente) |
| monitores | genera `~/.config/hypr/monitors.lua` desde lo conectado: modo nativo + refresh máximo de cada monitor, vertical centrado al lado del principal. Valida con `hyprctl configerrors` y releyendo el estado en vivo; si falla, restaura el respaldo |

## Flags

```
--check             solo verifica, no escribe ni instala
--no-update         omite omarchy update
--no-gaming         omite paquetes de gaming
--vertical a,b      qué monitores van verticales (o 'none')
--side left|right   lado del vertical (default: left)
--align center|top  alineación del rotado (default: center)
--scale N           escala de los monitores (default: 1)
--gdk-scale N       GDK_SCALE (default: 1)
```

Sin terminal y con 2 monitores, el secundario se pone vertical automáticamente;
con terminal pregunta primero.

## Juegos (Steam/Proton)

El bootstrap deja preparado:

- `gamemode`, `mangohud`, `gamescope`, `xorg-xrandr` instalados
- la salida principal marcada como `primary` en XWayland (`xrandr --output <principal> --primary`, con autostart) — sin esto los juegos X11 eligen la salida del origen (0,0) o la combinada de 3640x1920 y dimensionan mal
- las ventanas `steam_app_*` en `float` — en ventana no se tilean ni pierden su tamaño

Opción de lanzamiento recomendada por juego (Steam → juego → Propiedades → Opciones de lanzamiento):

```
gamemoderun mangohud gamescope -f -W 2560 -H 1440 -r 165 -- %command%
```

- `gamescope -f -W 2560 -H 1440 -r 165`: superficie fija 1440p@165 → el juego dimensiona igual con uno, dos o cero monitores configurados
- `gamemoderun`: prioridades de CPU para el juego
- `mangohud`: HUD de FPS

Si juegas en el monitor vertical: `-W 1080 -H 1920 -r 75`.

En un equipo nuevo, añade además la regla float a `~/.config/hypr/hyprland.lua`
(el bootstrap la escribe solo con marcadores `game-rules`):

```lua
o.window({ class = "steam_app_.*" }, { float = true, monitor = "DP-1", fullscreen = true, idle_inhibit = "fullscreen" })
```

> Nota: los matchers de Hyprland son *full-match* (RE2 `FullMatch`): sin `.*`
> al final, `^steam_app_` no casa con `steam_app_123` ni `Steam` con
> `Steam Big Picture Mode`.

## Restaurar

La primera ejecución deja `~/.config/hypr/monitors.lua.bak` con tu configuración
anterior. Para volver: `cp ~/.config/hypr/monitors.lua.bak ~/.config/hypr/monitors.lua && hyprctl reload`.

## Publicar

Repo: `github.com/ChaminnPM/omarchy-setup` (remoto SSH ya configurado).

```bash
git add -A && git commit -m "cambio" && git push
```
