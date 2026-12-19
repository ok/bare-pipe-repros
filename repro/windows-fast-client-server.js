// An owner-only server that answers whoever it accepts.
//
//   bare repro/windows-fast-client-server.js <pipe> <bare-pipe module path> <serve ms>
const [path, modulePath, serveMs] = Bare.argv.slice(2)
const Pipe = require(modulePath)

const server = Pipe.createServer((pipe) => {
  pipe.on('error', () => {})
  pipe.end('hello\n')
})

server.listen({ path, ownerOnly: true }, () => console.log('listening'))

setTimeout(() => server.close(() => Bare.exit(0)), Number(serveMs))
