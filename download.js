const fs = require("fs");
const path = require("path");
const { exec } = require("child_process");

// Config
const LIST_FILE = process.argv[2] || "list.json";
const REFERER = process.env.REFERER || "https://airtribe.live/";
const USER_AGENT =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36";

// Colors (console)
const log = {
  green: (msg) => console.log("\x1b[32m%s\x1b[0m", msg),
  red: (msg) => console.log("\x1b[31m%s\x1b[0m", msg),
  yellow: (msg) => console.log("\x1b[33m%s\x1b[0m", msg),
  blue: (msg) => console.log("\x1b[34m%s\x1b[0m", msg),
  grey: (msg) => console.log("\x1b[90m%s\x1b[0m", msg),
};

// Check list file
if (!fs.existsSync(LIST_FILE)) {
  log.red(`✗ List file not found: ${LIST_FILE}`);
  process.exit(1);
}

// Read JSON
let list;
try {
  list = JSON.parse(fs.readFileSync(LIST_FILE, "utf-8"));
} catch (e) {
  log.red("✗ Invalid JSON");
  process.exit(1);
}

if (!list.length) {
  log.red("✗ List is empty");
  process.exit(1);
}

const TOTAL = list.length;

log.blue("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
log.blue("  Batch Mux Downloader (JS)");
log.blue("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
console.log(`List: ${LIST_FILE}`);
console.log(`Items: ${TOTAL}`);
console.log("");

// Helpers
function sanitizeName(name) {
  return name
    .replace(/[\/\\:*?"<>|]/g, "_")
    .replace(/\s+/g, "_")
    .replace(/^_+|_+$/g, "");
}

function resolveOutputPath(rawPath, rawName) {
  rawPath = rawPath.replace(/\/$/, "");

  if (rawName) {
    let clean = sanitizeName(rawName)
      .replace(/\.mp4$/i, "");
    return path.join(rawPath, clean + ".mp4");
  } else {
    if (path.extname(rawPath)) {
      return rawPath.replace(path.extname(rawPath), ".mp4");
    }
    return rawPath + ".mp4";
  }
}

function runFFmpeg(url, outputFile) {
  return new Promise((resolve, reject) => {
    const dir = path.dirname(outputFile);
    if (!fs.existsSync(dir)) fs.mkdirSync(dir, { recursive: true });

    const cmd = `ffmpeg -y -loglevel warning \
-headers "Referer: ${REFERER}" \
-user_agent "${USER_AGENT}" \
-i "${url}" \
-map 0:v:0 -map 0:a:0 \
-c copy \
-bsf:a aac_adtstoasc \
-movflags +faststart \
"${outputFile}"`;

    exec(cmd, (err) => {
      if (err) reject(err);
      else resolve();
    });
  });
}

// Stats
let SUCCESS = 0;
let FAILED = 0;
let SKIPPED = 0;

async function processAll() {
  for (let i = 0; i < list.length; i++) {
    const { url, path: rawPath, name } = list[i];
    const prefix = `[${i + 1}/${TOTAL}]`;

    if (!url || !rawPath) {
      log.red(`${prefix} ✗ Missing fields`);
      FAILED++;
      continue;
    }

    const outputFile = resolveOutputPath(rawPath, name);

    if (fs.existsSync(outputFile)) {
      log.grey(`${prefix} SKIP ${outputFile}`);
      SKIPPED++;
      continue;
    }

    log.yellow(`${prefix} ↓ ${outputFile}`);
    log.grey(`   from: ${url}`);

    try {
      await runFFmpeg(url, outputFile);
      log.green(`${prefix} ✓ Done`);
      SUCCESS++;
    } catch (err) {
      log.red(`${prefix} ✗ Failed`);
      if (fs.existsSync(outputFile)) fs.unlinkSync(outputFile);
      FAILED++;
    }
  }

  console.log("");
  log.blue("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
  console.log(`✓ Downloaded: ${SUCCESS}`);
  console.log(`• Skipped:    ${SKIPPED}`);
  console.log(`✗ Failed:     ${FAILED}`);
  log.blue("━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━");
}

processAll();