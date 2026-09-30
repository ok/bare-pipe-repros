// Connects, prints what the server sent and who the server is, then leaves.
//
//   bare repro/client.js <socket-or-pipe-path> [bare-pipe module path]
const [path, modulePath = 'bare-pipe'] = Bare.argv.slice(2)
const Pipe = require(modulePath)

const log = (event, fields = {}) => console.log(JSON.stringify({ side: 'client', event, ...fields }))

const pipe = new Pipe(path)
pipe.on('connect', () => {
  let server = 'unknown (bare-pipe has no remoteCredentials())'
  if (typeof pipe.remoteCredentials === 'function') server = pipe.remoteCredentials()
  log('connected', { server })
})
pipe.on('data', (data) => log('received', { data: data.toString().trim() }))
pipe.on('error', (err) => log('error', { code: err.code }))
pipe.on('close', () => Bare.exit(0))
