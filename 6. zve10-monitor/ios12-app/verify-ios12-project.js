'use strict';

const assert = require('assert');
const fs = require('fs');
const path = require('path');

const APP_DIR = __dirname;
const SOURCES_DIR = path.join(APP_DIR, 'Sources');
const PARENT_WORKFLOW = path.join(APP_DIR, '..', '.github', 'workflows', 'build-ios12-ipa.yml');
const LOCAL_WORKFLOW = path.join(APP_DIR, '.github', 'workflows', 'build-ios12-ipa.yml');

const EXPECTED_SOURCES = [
  'ZVTypes.h',
  'ZVTypes.m',
  'ZVSonyClient.h',
  'ZVSonyClient.m',
  'ZVImageProcessor.h',
  'ZVImageProcessor.m',
  'ZVOverlayView.h',
  'ZVOverlayView.m',
  'ZVMonitorViewController.h',
  'ZVMonitorViewController.m',
  'AppDelegate.h',
  'AppDelegate.m',
  'main.m'
];

const FORBIDDEN_IOS13_APIS = [
  'UIWindowScene',
  'UISceneDelegate',
  'UIApplicationSceneManifest',
  'systemImageNamed:',
  'systemBackgroundColor',
  'secondarySystemBackgroundColor',
  'labelColor',
  'UniformTypeIdentifiers',
  'UTType',
  'initForOpeningContentTypes:'
];

function stripObjCCommentsAndStrings(src) {
  let out = '';
  let i = 0;
  while (i < src.length) {
    const ch = src[i];
    const next = src[i + 1];
    // Block comment
    if (ch === '/' && next === '*') {
      i += 2;
      while (i < src.length && !(src[i] === '*' && src[i + 1] === '/')) i++;
      i += 2;
      continue;
    }
    // Line comment
    if (ch === '/' && next === '/') {
      i += 2;
      while (i < src.length && src[i] !== '\n') i++;
      continue;
    }
    // Objective-C or C string literal
    if (ch === '"') {
      i++;
      while (i < src.length) {
        if (src[i] === '\\') {
          i += 2;
          continue;
        }
        if (src[i] === '"') {
          i++;
          break;
        }
        i++;
      }
      out += '""';
      continue;
    }
    // Char literal
    if (ch === '\'') {
      i++;
      while (i < src.length) {
        if (src[i] === '\\') {
          i += 2;
          continue;
        }
        if (src[i] === '\'') {
          i++;
          break;
        }
        i++;
      }
      out += '\'\'';
      continue;
    }
    out += ch;
    i++;
  }
  return out;
}

function checkBalancedDelimiters(code, fileLabel) {
  const stack = [];
  const pairs = { '(': ')', '{': '}', '[': ']' };
  const closeToOpen = { ')': '(', '}': '{', ']': '[' };
  for (let i = 0; i < code.length; i++) {
    const c = code[i];
    if (pairs[c]) {
      stack.push(c);
    } else if (closeToOpen[c]) {
      assert(stack.length > 0, fileLabel + ': unexpected closing "' + c + '"');
      const top = stack.pop();
      assert.strictEqual(top, closeToOpen[c], fileLabel + ': mismatched "' + top + '" vs "' + c + '"');
    }
  }
  assert.strictEqual(stack.length, 0, fileLabel + ': unclosed delimiters: ' + stack.join(''));
}

function ensureLF(filePath) {
  const raw = fs.readFileSync(filePath);
  if (raw.includes(0x0d)) {
    const fixed = Buffer.from(raw.toString('utf8').replace(/\r\n/g, '\n'), 'utf8');
    fs.writeFileSync(filePath, fixed);
  }
  const verify = fs.readFileSync(filePath);
  assert.strictEqual(verify.includes(0x0d), false, path.basename(filePath) + ' must use strict LF line endings (no CR)');
}

function run() {
  console.log('1) Checking all Objective-C source & header files...');
  for (const file of EXPECTED_SOURCES) {
    const full = path.join(SOURCES_DIR, file);
    assert(fs.existsSync(full), 'Missing source file: ' + file);
    const content = fs.readFileSync(full, 'utf8');

    for (const api of FORBIDDEN_IOS13_APIS) {
      assert.strictEqual(content.includes(api), false, file + ' uses forbidden iOS 13+ API: ' + api);
    }

    // Check local #import statements resolve
    const importMatches = content.matchAll(/#import\s+"([^"]+)"/g);
    for (const m of importMatches) {
      const impPath = path.join(SOURCES_DIR, m[1]);
      assert(fs.existsSync(impPath), file + ': missing #import target "' + m[1] + '"');
    }

    const stripped = stripObjCCommentsAndStrings(content);
    checkBalancedDelimiters(stripped, file);

    // Check @interface / @protocol / @implementation vs @end
    const blocksOpen = (stripped.match(/@(interface|protocol|implementation)\b/g) || []).length;
    const blocksClose = (stripped.match(/@end\b/g) || []).length;
    // Note: forward declarations like @protocol Foo; don't occur here; all blocks pair with @end
    assert.strictEqual(blocksOpen, blocksClose, file + ': @interface/@protocol/@implementation count (' + blocksOpen + ') != @end (' + blocksClose + ')');
  }

  console.log('2) Checking Info.plist...');
  const plistPath = path.join(APP_DIR, 'Resources', 'Info.plist');
  assert(fs.existsSync(plistPath), 'Missing Info.plist');
  const plist = fs.readFileSync(plistPath, 'utf8');
  for (const api of FORBIDDEN_IOS13_APIS) {
    assert.strictEqual(plist.includes(api), false, 'Info.plist contains forbidden key: ' + api);
  }
  assert(plist.includes('<key>CFBundleExecutable</key>') && plist.includes('<string>ZVMonitorPlus</string>'));
  assert(plist.includes('<key>MinimumOSVersion</key>') && plist.includes('<string>12.0</string>'));
  assert(plist.includes('<key>NSAllowsArbitraryLoads</key>') && plist.includes('<true/>'));

  console.log('3) Checking build scripts & GitHub Actions workflows (LF line endings)...');
  const lfFiles = [
    path.join(APP_DIR, 'build-ipa.sh'),
    path.join(APP_DIR, 'Makefile'),
    PARENT_WORKFLOW,
    LOCAL_WORKFLOW
  ];
  for (const lfFile of lfFiles) {
    assert(fs.existsSync(lfFile), 'Missing build/CI file: ' + lfFile);
    ensureLF(lfFile);
  }

  const shText = fs.readFileSync(path.join(APP_DIR, 'build-ipa.sh'), 'utf8');
  assert(shText.includes('-arch arm64'), 'build-ipa.sh must compile arm64');
  assert(shText.includes('-miphoneos-version-min=12.0'), 'build-ipa.sh must target iOS 12.0');
  assert(shText.includes('APP_NAME="ZVMonitorPlus"'));
  assert(shText.includes('${APP_NAME}-iOS12-Jailbreak.ipa'));
  assert(shText.includes('${APP_NAME}-iOS12-Unsigned.ipa'));

  const wf1 = fs.readFileSync(PARENT_WORKFLOW, 'utf8');
  const wf2 = fs.readFileSync(LOCAL_WORKFLOW, 'utf8');
  assert.strictEqual(wf1, wf2, 'Parent and ios12-app workflow YAML files should match');
  assert(wf1.includes('runs-on: macos-15'));

  console.log('ALL IOS 12 PROJECT CHECKS PASSED!');
}

run();
