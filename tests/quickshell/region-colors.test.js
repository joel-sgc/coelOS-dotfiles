// Region picker colours (home/quickshell/island/Parts.js):  python3 tests/run.py region-colors
// Every colour mode must shade the screen, so an open picker is always visible.
const fs = require('fs');
const path = require('path');
const src = fs
  .readFileSync(
    path.join(
      __dirname,
      '..',
      '..',
      'home',
      'quickshell',
      'island',
      'Parts.js',
    ),
    'utf8',
  )
  .replace(/^\.pragma library\s*$/m, '');
// setPalette() is never called here, so C keeps its built-in One Dark
// defaults -- this tests the real fallback values, same as before.
const P = new Function(src + '\nreturn { accent, dimColor, fillColor, C };')();

const results = [];
function test(name, fn) {
  try {
    fn();
    results.push({ name, ok: true });
  } catch (e) {
    results.push({ name, ok: false, error: e.message });
  }
}
function eq(a, b) {
  if (a !== b) throw new Error('expected ' + b + ', got ' + a);
}

for (const name of ['purple', 'green', 'low_contrast', 'no-such-colour']) {
  test(name + ' shades the screen and fills the box', () => {
    eq(P.dimColor(name), '#9e282c34');
    eq(P.fillColor(name), '#0fd55fde');
  });
}

test('accent follows the name, purple when unknown', () => {
  eq(P.accent('green'), P.C.gr);
  eq(P.accent('low_contrast'), '#00000000');
  eq(P.accent('no-such-colour'), P.C.pu);
});

const failed = results.filter((r) => !r.ok).length;
module.exports = { passed: results.length - failed, failed, results };
if (require.main === module) {
  for (const r of results)
    if (!r.ok) console.log('FAIL ' + r.name + ': ' + r.error);
  console.log(module.exports.passed + ' passed, ' + failed + ' failed');
  process.exit(failed ? 1 : 0);
}
