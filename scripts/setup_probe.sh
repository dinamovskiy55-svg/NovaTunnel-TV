#!/bin/sh
# Read-only state query for both installed and fresh TVs.
BASE=/var/lib/novatunnel-tv
RUN="$BASE/run"
if [ "$(id -u)" != 0 ]; then
  printf '%s\n' 'SETUP_ERROR: Homebrew root service required'; exit 0
fi
if [ -L "$BASE" ]; then
  printf '%s\n' 'SETUP_ERROR: Unsafe installation directory'; exit 0
fi
if [ -x "$BASE/controller.sh" ] && [ ! -L "$BASE/controller.sh" ]; then
  exec /bin/sh "$BASE/controller.sh" "$1"
fi
case "$1" in
catalog)
  printf '%s\n' 'SETUP|1';;
status)
  if [ -d "$RUN" ]; then
    if [ -f "$RUN/pid" ]; then
      read -r PID < "$RUN/pid"
      case "$PID" in ''|*[!0-9]*) printf '%s\n' 'SETUP_ERROR: Invalid installation state'; exit 0;; esac
      if ! kill -0 "$PID" 2>/dev/null; then printf '%s\n' 'SETUP_ERROR: Installation interrupted; recovery required'; exit 0; fi
    fi
    if [ -f "$RUN/state" ]; then cat "$RUN/state"; else printf '%s\n' 'INSTALLING CHECK'; fi
  elif [ -f "$BASE/setup-error" ] && [ ! -L "$BASE/setup-error" ]; then
    printf 'SETUP_ERROR: '; head -c 200 "$BASE/setup-error"; printf '\n'
  else
    printf '%s\n' 'SETUP_REQUIRED'
  fi;;
*) exit 1;;
esac
