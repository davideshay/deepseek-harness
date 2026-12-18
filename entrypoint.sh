#!/bin/sh
set -eu
umask 077

# dsh 0.2.x removed settings.yaml: on first boot it renames the file to
# settings.yaml.imported and imports each section into the profile patch
# (profiles/web/cordis.patch.yml). Seeding settings.yaml is the sanctioned way
# to give a FRESH volume its providers, but it must run exactly once, before
# that import, and NEVER again — re-seeding would clobber your (UI-edited)
# profile patch every boot. Guard on all three absences.
SEED="/usr/local/share/dsh/settings.defaults.yaml"
PROFILE_PATCH="$DSH_HOME/profiles/web/cordis.patch.yml"
if [ ! -f "$DSH_HOME/settings.yaml" ] \
   && [ ! -f "$DSH_HOME/settings.yaml.imported" ] \
   && { [ ! -f "$PROFILE_PATCH" ] || [ "$(tr -d '[:space:]' < "$PROFILE_PATCH")" = "[]" ]; } \
   && [ -f "$SEED" ]; then
  cp "$SEED" "$DSH_HOME/settings.yaml"
  echo "entrypoint: seeded settings.yaml (first boot; dsh imports + archives it)"
fi

if [ -d /etc/skel ]; then
  cp -Rn /etc/skel/. "$HOME/" 2>/dev/null || true
fi
[ -f "${DSH_HOME}/.credentials.yaml" ] && chmod 600 "${DSH_HOME}/.credentials.yaml"

# ── Plugin seed: dsh-searxng ──────────────────────────────────────────────
# 'allow-version' only records an exact-version exemption in
# profiles/web/compatibility.json; the install itself is a pnpm 'add' that
# merges dependencies + bundles into the profile package.json. All of this
# state lives under $DSH_HOME (the PVC) and cannot be baked into the image,
# so run it every boot. Guarded on the dependency already being present, so
# steady-state boots are a no-op. A failure here must never take down the
# app itself → warn and continue.
PLUGIN=dsh-searxng
PLUGIN_VERSION=0.4.0
if ! grep -q "\"$PLUGIN\"" "$DSH_HOME/profiles/web/package.json" 2>/dev/null; then
  DSHV="$(dsh --version 2>/dev/null || true)"
  if [ -n "$DSHV" ] \
     && dsh plugin --profile web allow-version "$PLUGIN@$PLUGIN_VERSION" --dsh-version "$DSHV" --accept-risk \
     && dsh plugin --profile web add "$PLUGIN@$PLUGIN_VERSION"; then
    echo "entrypoint: seeded $PLUGIN@$PLUGIN_VERSION (exempted for DSH $DSHV)"
  else
    echo "entrypoint: WARN — could not seed $PLUGIN; continuing without it" >&2
  fi
fi



# ── Webserver bind ──────────────────────────────────────────────────────────
# dsh web now has a native --host that takes one concrete local interface IP
# (wildcards rejected). Resolve it at RUNTIME from the real interfaces rather
# than from Downward-API $(POD_IP): the CNI may not have programmed eth0 at
# container-create time, which is exactly what caused
#   listen EADDRNOTAVAIL: address not available <podIP>
# when --host was expanded statically. os.networkInterfaces() lists only what
# is bound RIGHT NOW, so the loop waits out the Flannel race.
resolve_bind() {
  _node='
    const os=require("os"), want=process.env.POD_IP||"";
    const seen=[];
    for (const n of Object.keys(os.networkInterfaces()))
      for (const a of os.networkInterfaces()[n]||[])
        if (!a.internal && String(a.family)==="IPv4") seen.push(a.address);
    if (want && seen.includes(want)) { console.log(want); process.exit(0); }
    if (seen.length)               { console.log(seen[0]); process.exit(0); }
    process.exit(1);
  '
  _i=0
  while [ "$_i" -lt 30 ]; do
    if _b="$(node -e "$_node" 2>/dev/null)" && [ -n "$_b" ]; then
      printf '%s' "$_b"; return 0
    fi
    _i=$((_i + 1)); sleep 1
  done
  return 1
}

BIND="$(resolve_bind)" || {
  echo "entrypoint: FATAL — no concrete IPv4 on any interface after 30s; CNI did not program the pod" >&2
  exit 1
}
echo "entrypoint: binding webserver on $BIND (POD_IP=${POD_IP:-unset})"

# App flags go after the profile name; --host appended here reaches `dsh web`.
exec dsh "$@" --host "$BIND"
