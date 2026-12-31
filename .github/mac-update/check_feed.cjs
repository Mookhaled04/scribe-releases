// Checks a Mac update feed folder the way electron-updater will read it:
//   node check_feed.cjs <feed dir> <expected version>
// latest-mac.yml names the version, and for each file its url, sha512 (base64) and size. The zip
// it names must be there with exactly that hash and size (else the download fails its checksum),
// its blockmap next to it (else every update is a full download), and the version must be the
// one built. Prints one line per check; exits 1 if any fails.
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const [dir, expected] = process.argv.slice(2);
const results = [];
const check = (ok, what) => { results.push(ok); console.log(`${ok ? 'ok  ' : 'FAIL'} ${what}`); };

// latest-mac.yml is flat YAML written by electron-builder: top-level keys and a files: list
function parseFeed(text) {
  const feed = { files: [] };
  let item = null;
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.replace(/\s+$/, '');
    if (!line) continue;
    const listItem = line.match(/^\s+-\s+(\w+):\s*(.*)$/);
    const nested = line.match(/^\s{4,}(\w+):\s*(.*)$/);
    const top = line.match(/^(\w+):\s*(.*)$/);
    const value = (v) => v.replace(/^'(.*)'$/, '$1').replace(/^"(.*)"$/, '$1');
    if (listItem) { item = { [listItem[1]]: value(listItem[2]) }; feed.files.push(item); }
    else if (nested && item) item[nested[1]] = value(nested[2]);
    else if (top) { item = null; if (top[2] !== '') feed[top[1]] = value(top[2]); }
  }
  return feed;
}

const ymlPath = path.join(dir, 'latest-mac.yml');
check(fs.existsSync(ymlPath), 'latest-mac.yml is in the feed');
if (!fs.existsSync(ymlPath)) process.exit(1);
const text = fs.readFileSync(ymlPath, 'utf8');
console.log(text.trim().split('\n').map((l) => '     | ' + l).join('\n'));
const feed = parseFeed(text);

check(feed.version === expected, `version is ${expected} (feed says ${feed.version})`);
const zips = feed.files.filter((f) => /\.zip$/.test(f.url || ''));
check(zips.length === 1, `one zip listed (${zips.length})`);
for (const f of zips) {
  const file = path.join(dir, decodeURIComponent(f.url));
  const there = fs.existsSync(file);
  check(there, `${f.url} is in the feed`);
  if (!there) continue;
  const bytes = fs.readFileSync(file);
  check(String(bytes.length) === String(f.size), `${f.url} size ${bytes.length} = listed ${f.size}`);
  const sha = crypto.createHash('sha512').update(bytes).digest('base64');
  check(sha === f.sha512, `${f.url} sha512 matches the feed`);
  check(fs.existsSync(file + '.blockmap'), `${f.url}.blockmap is next to it (small downloads)`);
  check(f.url.includes(expected), `${f.url} carries the version in its name (the updater's old-blockmap lookup)`);
}
check(feed.path === undefined || zips.some((f) => f.url === feed.path), `path (${feed.path}) is the listed zip`);
check(feed.sha512 === undefined || zips.some((f) => f.sha512 === feed.sha512), 'top-level sha512 is the zip\'s');
check(Boolean(feed.releaseDate) && !Number.isNaN(Date.parse(feed.releaseDate)), `releaseDate parses (${feed.releaseDate})`);

const failed = results.filter((ok) => !ok).length;
console.log(failed ? `${failed} check(s) failed` : 'feed ok');
process.exit(failed ? 1 : 0);
