#!/bin/sh
set -eu
umask 077

# Fresh-volume bootstrap ONLY. dsh 0.2.x removed settings.yaml: on first boot
# it renames it to settings.yaml.imported and imports each section into the
# profile patch (profiles/web/cordis.patch.yml). So seeding settings.yaml is
# the sanctioned way to give an EMPTY volume its providers — but it must run
# exactly once, before the migration, and never again, or it clobbers your
# (UI-edited) profile patch every boot. Guard on all three absence conditions.
SEED="/usr/local/share/dsh/settings.defaults.yaml"
PROFILE_PATCH="$DSH_HOME/profiles/web/cordis.patch.yml"
if [ ! -f "$DSH_HOME/settings.yaml" ] \
   && [ ! -f "$DSH_HOME/settings.yaml.imported" ] \
   && { [ ! -f "$PROFILE_PATCH" ] || [ "$(tr -d '[:space:]' < "$PROFILE_PATCH")" = "[]" ]; } \
   && [ -f "$SEED" ]; then
  cp "$SEED" "$DSH_HOME/settings.yaml"
  chown "$(id -u):$(id -g)" "$DSH_HOME/settings.yaml" 2>/dev/null || true
  echo "entrypoint: seeded settings.yaml from defaults (first boot; dsh will import + archive it)"
fi

if [ -d /etc/skel ]; then
  cp -Rn /etc/skel/. "$HOME/" 2>/dev/null || true
fi
[ -f "${DSH_HOME}/.credentials.yaml" ] && chmod 600 "${DSH_HOME}/.credentials.yaml"

# Bind is done by dsh's native --host/--port flags in the manifest args.
# This entrypoint MUST NOT write profiles/web/cordis.patch.yml — that file is
# where the settings migration lands and where the Settings UI persists edits.
# Overwriting it here is what wiped the provider list on every restart.
exec dsh "$@"
