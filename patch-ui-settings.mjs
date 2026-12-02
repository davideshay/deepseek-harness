// Keeps Settings working in remote (non-loopback) browsers, on whatever
// @deepseek-ai/dsh@latest currently is. Same filename, same CLI contract as
// before, so the Dockerfile's `node x && node x --check && rm x` still fits:
//   (no flag) -> repair, then verify the repair landed
//   --check   -> verify only, no writes; fatal if a gate is still present
//
// HISTORY (upstream #5829). Older dsh picked settings persistence with
//     ctx.remote.$host.isLoopback ? 'host' : 'memory'
// and 'memory' short-circuits the settings mirror before any wire read, so every
// browser not on localhost loses the whole Settings surface -- Settings -> Models
// fails with "settings are unavailable in this browser". This image is only ever
// opened over the network, so that gate also removes the one UI that writes
// $DSH_HOME/.credentials.yaml (provider API key + session signing key).
//
// FIXED UPSTREAM in 0.2.2-rc.5: the gate is deleted and the mirror always reads
// the Host document (verified across a full install: no `persistence`, no
// `isLoopback`, no 'memory'; the mirror snapshot lost its persistence state; the
// plugin README's limitation became "Host preferences are shared across
// authenticated entries"). It arrived as an unconditional read, NOT a config
// field, so no settings.defaults.yaml key substitutes for this step.
//
// BECAUSE THIS BUILD RIDES @latest, both shapes must be tolerated:
//   gate present   -> rewrite to host:host and re-read to prove it took
//   gate absent    -> exit 0, nothing to do (the fixed release)
//   gate survived  -> exit 1: the pattern moved and we cannot trust the repair
//   no gate, and no wired mirror either -> WARN without failing: the plugin moved,
//     so this script is blind, and a red build on a probably-fine release is
//     worse than a log line telling you to verify Settings -> Models by hand.
// The quote class covers ' " and ` : old ESM bundles ship double quotes, current
// browser bundles emit backticks. The /api trust fence keys on isLoopbackHost()
// and returns hostnames, never the literal 'memory', so it is never matched.
import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

const arg = (n) => process.argv.find((a) => a.startsWith(`--${n}=`))?.slice(n.length + 3)
const ROOT = arg('root') ?? '/usr/local/lib/node_modules'
const CHECK = process.argv.includes('--check')
const GATES = [/\?\s*(['"`])host\1\s*:\s*(['"`])memory\1/g, /\?\s*(['"`])memory\1\s*:\s*(['"`])host\1/g]
const toHost = (_m, q) => `? ${q}host${q} : ${q}host${q}`
const WIRED = ['settings/document-updated', 'settings.describe']

let version = 'unknown'
try { version = JSON.parse(readFileSync(join(ROOT, '@deepseek-ai/dsh', 'package.json'), 'utf8')).version } catch {}

const files = []
const walk = (dir) => {
  let entries
  try { entries = readdirSync(dir, { withFileTypes: true }) } catch { return }
  for (const e of entries) {
    const p = join(dir, e.name)
    if (e.isDirectory()) walk(p)
    else if (/\.(?:js|mjs|cjs)$/u.test(e.name)) files.push(p)
  }
}
walk(ROOT)

if (files.length === 0) {
  console.warn(`ui-settings: WARN -- no JS found under ${ROOT}; nothing could be checked.`)
  process.exit(0)
}

const count = (src, rx) => { rx.lastIndex = 0; return src.match(rx)?.length ?? 0 }

let occurrences = 0
let touched = 0
let wired = 0
for (const file of files) {
  let src
  try { src = readFileSync(file, 'utf8') } catch { continue }
  let inThisFile = 0
  for (const rx of GATES) {
    const n = count(src, rx)
    if (n === 0) continue
    inThisFile += n
    src = src.replace(GATES[0], toHost).replace(GATES[1], toHost)
  }
  if (inThisFile > 0) {
    occurrences += inThisFile
    touched++
    if (!CHECK) writeFileSync(file, src)
    console.log(`ui-settings: ${CHECK ? 'found' : 'patched'} ${inThisFile} gate occurrence(s) in ${file}`)
  }
  if (src.includes('@deepseek-ai/dsh-client-ui-settings') && WIRED.some((m) => src.includes(m))) wired++
}

// Re-read from disk: proves the write landed and the replacement is right, which
// is the only way to catch a pattern that moved rather than disappeared.
let residual = 0
for (const file of files) {
  let src
  try { src = readFileSync(file, 'utf8') } catch { continue }
  for (const rx of GATES) {
    const n = count(src, rx)
    if (n > 0) { residual += n; console.error(`ui-settings: RESIDUAL gate x${n} -- ${file}`) }
  }
}

if (residual > 0) {
  console.error(`ui-settings: FATAL -- ${residual} gate occurrence(s) present${CHECK ? ' (verify pass)' : ' after the rewrite'} in ${files.length} file(s).`)
  console.error('The upstream shape moved and this script cannot trust its own repair:')
  console.error('remote browsers would silently lose Settings. Open the file above, update GATES,')
  console.error('or dispatch the workflow with dsh_version set to the last known-good version.')
  process.exit(1)
}
if (occurrences > 0) {
  console.log(`ui-settings: OK -- forced host persistence, ${occurrences} occurrence(s) in ${touched} file(s); dsh ${version} still has the #5829 gate`)
  process.exit(0)
}
if (wired === 0) {
  console.warn(`ui-settings: WARN -- no gate AND no wired settings mirror in ${files.length} file(s) of dsh ${version}.`)
  console.warn('ui-settings: WARN -- this release moved the plugin, so this check is blind:')
  console.warn('ui-settings: WARN -- open Settings -> Models from a non-localhost URL before trusting the image.')
  process.exit(0)
}
console.log(`ui-settings: OK -- dsh ${version} has no memory-mode gate; settings mirror wired in ${wired} bundle(s) (upstream fix present)`)
