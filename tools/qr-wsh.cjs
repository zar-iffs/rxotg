// Runs the bundled WSH QR script under Node with a WScript shim (stands in for cscript.exe).
const fs = require('fs'), vm = require('vm');
const [script, url] = process.argv.slice(2);
const WScript = { Arguments: { Item: i => [url][i] }, Echo: s => process.stdout.write(s + '\r\n'), StdErr: { WriteLine: s => process.stderr.write(s + '\n') }, Quit: c => process.exit(c) };
vm.runInNewContext(fs.readFileSync(script, 'utf8'), { WScript, Error, Array, Math, String, Number, RegExp });
