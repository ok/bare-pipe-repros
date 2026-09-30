// A local server that writes something private to whoever connects, the way a daemon answers its
// client. Run it as one user and connect as another to see who gets in, and whether the server can
// tell who they are.
//
//   bare repro/server.js <socket-or-pipe-path> <plain|owner-only> [bare-pipe module path] [serve ms]
const fs = require('bare-fs')
const [path, mode = 'plain', modulePath = 'bare-pipe', serveMs = '2500'] = Bare.argv.slice(2)
const Pipe = require(modulePath)

const log = (event, fields = {}) => console.log(JSON.stringify({ side: 'server', event, ...fields }))

const server = Pipe.createServer((pipe) => {
  let peer = 'unknown (bare-pipe has no remoteCredentials())'
  if (typeof pipe.remoteCredentials === 'function') peer = pipe.remoteCredentials()
  log('connection', { peer })
  pipe.on('error', () => {})
  pipe.end('private data for the owner\n')
})

server.on('error', (err) => {
  log('error', { code: err.code, message: err.message })
  Bare.exit(1)
})

const opts = mode === 'owner-only' ? { path, ownerOnly: true } : { path }
server.listen(opts, () => {
  const fields = { mode }
  if (Bare.platform !== 'win32') fields.socketMode = (fs.statSync(path).mode & 0o777).toString(8)
  log('listening', fields)
})

// Serve for a fixed window, then leave: the repro is driven by a script, not a person.
setTimeout(() => server.close(() => Bare.exit(0)), Number(serveMs))
