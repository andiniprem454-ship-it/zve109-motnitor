'use strict';

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const http = require('http');

const {
  SonyLiveViewParser,
  buildPtpIpPacket,
  parseDeviceDescriptionXml,
  PTP_PACKET
} = require('./sony-ptpip');
const { createMonitorServer } = require('./server');

function makeSonyLiveViewPacket(jpegBuf, paddingLen) {
  const pad = paddingLen || 0;
  const common = Buffer.alloc(8, 0);
  common[0] = 0xff;
  common[1] = 0x01;
  common.writeUInt16BE(42, 2);
  common.writeUInt32BE(123456, 4);

  const payloadHdr = Buffer.alloc(128, 0);
  payloadHdr[0] = 0x24; // '$'
  payloadHdr[1] = 0x35; // '5'
  payloadHdr[2] = 0x68; // 'h'
  payloadHdr[3] = 0x79; // 'y'
  payloadHdr[4] = (jpegBuf.length >> 16) & 0xff;
  payloadHdr[5] = (jpegBuf.length >> 8) & 0xff;
  payloadHdr[6] = jpegBuf.length & 0xff;
  payloadHdr[7] = pad & 0xff;

  return Buffer.concat([common, payloadHdr, jpegBuf, Buffer.alloc(pad, 0xaa)]);
}

function httpRequest(port, method, reqPath, bodyBuf, headers) {
  return new Promise((resolve, reject) => {
    const req = http.request(
      {
        hostname: '127.0.0.1',
        port,
        path: reqPath,
        method,
        headers: headers || {}
      },
      (res) => {
        const chunks = [];
        res.on('data', (c) => chunks.push(c));
        res.on('end', () => {
          resolve({
            statusCode: res.statusCode,
            headers: res.headers,
            body: Buffer.concat(chunks)
          });
        });
      }
    );
    req.on('error', reject);
    if (bodyBuf) req.write(bodyBuf);
    req.end();
  });
}

async function runTests() {
  console.log('1) Checking PTP/IP packet builder...');
  const pkt = buildPtpIpPacket(PTP_PACKET.PING, Buffer.from([1, 2, 3, 4]));
  assert.strictEqual(pkt.readUInt32LE(0), 12);
  assert.strictEqual(pkt.readUInt32LE(4), PTP_PACKET.PING);
  assert.deepStrictEqual(pkt.subarray(8), Buffer.from([1, 2, 3, 4]));

  console.log('2) Checking dd.xml parser...');
  const xml =
    '<?xml version="1.0"?><root><device><friendlyName>ZV-E10 Test</friendlyName>' +
    '<modelName>ZV-E10</modelName>' +
    '<X_ScalarWebAPI_ActionList_URL>http://192.168.122.1:8080/sony</X_ScalarWebAPI_ActionList_URL>' +
    '<X_LiveviewURL>http://192.168.122.1:60152/liveviewstream?foo=1&amp;bar=2</X_LiveviewURL>' +
    '</device></root>';
  const desc = parseDeviceDescriptionXml(xml, 'http://192.168.122.1:64321/dd.xml');
  assert.strictEqual(desc.friendlyName, 'ZV-E10 Test');
  assert.strictEqual(desc.liveviewUrl, 'http://192.168.122.1:60152/liveviewstream?foo=1&bar=2');
  assert.strictEqual(desc.scalarActionUrl, 'http://192.168.122.1:8080/sony/camera');

  console.log('3) Checking SonyLiveViewParser split chunks + garbage resync...');
  const parser = new SonyLiveViewParser();
  const frames = [];
  parser.on('frame', (f) => frames.push(f));

  const fakeJpeg1 = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0xff, 0xd9]);
  const fakeJpeg2 = Buffer.from([0xff, 0xd8, 0xaa, 0xbb, 0xcc, 0xdd, 0xff, 0xd9]);
  const combined = Buffer.concat([
    Buffer.from([0x11, 0x22, 0x33, 0xff, 0x00, 0x99]), // garbage prefix
    makeSonyLiveViewPacket(fakeJpeg1, 5),
    makeSonyLiveViewPacket(fakeJpeg2, 0)
  ]);

  // Feed in odd 17-byte chunks
  for (let i = 0; i < combined.length; i += 17) {
    parser.push(combined.subarray(i, i + 17));
  }
  assert.strictEqual(frames.length, 2, 'Should extract exactly 2 JPEG frames');
  assert.deepStrictEqual(frames[0], fakeJpeg1);
  assert.deepStrictEqual(frames[1], fakeJpeg2);

  console.log('4) Checking strict ES5 in public/monitor.js & no flex gap in public/styles.css...');
  const monitorJs = fs.readFileSync(path.join(__dirname, 'public', 'monitor.js'), 'utf8');
  const forbiddenEs6 = [
    { name: 'let declaration', re: /\blet\s+[a-zA-Z_$]/ },
    { name: 'const declaration', re: /\bconst\s+[a-zA-Z_$]/ },
    { name: 'arrow function', re: /=>/ },
    { name: 'template literal', re: /`/ },
    { name: 'async/await', re: /\b(async|await)\b/ },
    { name: 'class keyword', re: /\bclass\s+[A-Z]/ },
    { name: 'optional chaining', re: /\?\./ },
    { name: 'nullish coalescing', re: /\?\?/ },
    { name: 'fetch API', re: /\bfetch\s*\(/ }
  ];
  for (const rule of forbiddenEs6) {
    assert.strictEqual(rule.re.test(monitorJs), false, 'Forbidden ES6+ found in monitor.js: ' + rule.name);
  }

  const stylesCss = fs.readFileSync(path.join(__dirname, 'public', 'styles.css'), 'utf8');
  assert.strictEqual(/(^|[\s;{])gap\s*:/m.test(stylesCss), false, 'Flex gap property must not exist in styles.css');

  console.log('5) Checking HTTP server endpoints & MJPEG stream...');
  const { server } = createMonitorServer();
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const port = server.address().port;

  try {
    const rIndex = await httpRequest(port, 'GET', '/');
    assert.strictEqual(rIndex.statusCode, 200);
    assert(rIndex.body.toString('utf8').includes('ZV MONITOR+'));

    const rSender = await httpRequest(port, 'GET', '/sender.html');
    assert.strictEqual(rSender.statusCode, 200);
    assert(rSender.body.toString('utf8').includes('PC USB &amp; Screen Bridge'));

    const rStatus1 = await httpRequest(port, 'GET', '/api/status');
    assert.strictEqual(rStatus1.statusCode, 200);
    const s1 = JSON.parse(rStatus1.body.toString('utf8'));
    assert.strictEqual(s1.mode, 'sim');

    const rMode = await httpRequest(
      port,
      'POST',
      '/api/mode',
      Buffer.from(JSON.stringify({ mode: 'usb-bridge' })),
      { 'Content-Type': 'application/json' }
    );
    assert.strictEqual(rMode.statusCode, 200);

    const rPush = await httpRequest(
      port,
      'POST',
      '/api/push-frame',
      fakeJpeg1,
      { 'Content-Type': 'image/jpeg', 'Content-Length': fakeJpeg1.length }
    );
    assert.strictEqual(rPush.statusCode, 200);
    const pushJson = JSON.parse(rPush.body.toString('utf8'));
    assert.strictEqual(pushJson.ok, true);

    const rFrame = await httpRequest(port, 'GET', '/api/frame.jpg');
    assert.strictEqual(rFrame.statusCode, 200);
    assert.deepStrictEqual(rFrame.body, fakeJpeg1);

    // Test MJPEG /stream header and initial frame delivery
    await new Promise((resolve, reject) => {
      const req = http.get({ hostname: '127.0.0.1', port, path: '/stream' }, (res) => {
        try {
          assert.strictEqual(res.statusCode, 200);
          assert(res.headers['content-type'].includes('multipart/x-mixed-replace'));
          let received = Buffer.alloc(0);
          res.on('data', (chunk) => {
            received = Buffer.concat([received, chunk]);
            if (received.includes(fakeJpeg1)) {
              req.destroy();
              resolve();
            }
          });
        } catch (e) {
          req.destroy();
          reject(e);
        }
      });
      req.on('error', (err) => {
        if (err.code !== 'ECONNRESET') reject(err);
      });
      setTimeout(() => {
        req.destroy();
        reject(new Error('Timeout waiting for MJPEG frame'));
      }, 2000);
    });
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }

  console.log('ALL TESTS PASSED!');
}

runTests().catch((err) => {
  console.error('TEST FAILED:', err);
  process.exit(1);
});
