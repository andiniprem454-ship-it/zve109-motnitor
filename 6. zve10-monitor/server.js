'use strict';

const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const { URL } = require('url');
const { discoverCameras, SonyPTPIPClient } = require('./sony-ptpip');

const PUBLIC_DIR = path.join(__dirname, 'public');
const MAX_UPLOAD_BYTES = 4 * 1024 * 1024;
const BOUNDARY = 'zvframe';

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon'
};

function getLanIpv4Addresses() {
  const nets = os.networkInterfaces();
  const urls = [];
  for (const name of Object.keys(nets)) {
    for (const iface of nets[name]) {
      if (iface.family === 'IPv4' && !iface.internal) {
        urls.push(iface.address);
      }
    }
  }
  return urls;
}

function createMonitorServer() {
  const state = {
    mode: 'sim', // 'sim' | 'sony-wifi' | 'usb-bridge'
    latestFrame: null,
    lastFrameAt: 0,
    frameTimestamps: [],
    recording: false,
    cameraIp: '192.168.122.1',
    cameraName: 'Sony ZV-E10',
    connected: false,
    logs: ['[init] ZV Monitor+ siap. Mode default: Cinema Simulator.']
  };

  const mjpegClients = new Set();
  const sonyClient = new SonyPTPIPClient();

  function addLog(msg) {
    state.logs.push(msg);
    if (state.logs.length > 80) {
      state.logs.shift();
    }
  }

  function pushFrame(jpegBuffer) {
    if (!jpegBuffer || jpegBuffer.length < 4) return;
    const now = Date.now();
    state.latestFrame = jpegBuffer;
    state.lastFrameAt = now;
    state.frameTimestamps.push(now);
    while (state.frameTimestamps.length > 0 && now - state.frameTimestamps[0] > 1500) {
      state.frameTimestamps.shift();
    }

    const header = Buffer.from(
      '--' + BOUNDARY + '\r\n' +
      'Content-Type: image/jpeg\r\n' +
      'Content-Length: ' + jpegBuffer.length + '\r\n\r\n',
      'ascii'
    );
    const tail = Buffer.from('\r\n', 'ascii');
    const chunk = Buffer.concat([header, jpegBuffer, tail]);

    for (const res of mjpegClients) {
      try {
        if (!res.destroyed && res.writable) {
          res.write(chunk);
        } else {
          mjpegClients.delete(res);
        }
      } catch (_) {
        mjpegClients.delete(res);
      }
    }
  }

  sonyClient.on('frame', (jpeg) => {
    if (state.mode === 'sony-wifi') {
      pushFrame(jpeg);
    }
  });

  sonyClient.on('log', (line) => {
    addLog(line);
  });

  sonyClient.on('status', (st) => {
    state.connected = !!st.connected;
    if (st.cameraName) state.cameraName = st.cameraName;
  });

  function computeFps() {
    const now = Date.now();
    while (state.frameTimestamps.length > 0 && now - state.frameTimestamps[0] > 1500) {
      state.frameTimestamps.shift();
    }
    if (state.frameTimestamps.length < 2) return 0;
    const span = (state.frameTimestamps[state.frameTimestamps.length - 1] - state.frameTimestamps[0]) / 1000;
    if (span <= 0) return 0;
    return Math.round((state.frameTimestamps.length - 1) / span);
  }

  function sendJson(res, statusCode, obj) {
    const body = JSON.stringify(obj);
    res.writeHead(statusCode, {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'Access-Control-Allow-Origin': '*'
    });
    res.end(body);
  }

  function readBody(req, maxBytes) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      let size = 0;
      req.on('data', (chunk) => {
        size += chunk.length;
        if (size > maxBytes) {
          req.destroy();
          return reject(new Error('Payload terlalu besar'));
        }
        chunks.push(chunk);
      });
      req.on('end', () => resolve(Buffer.concat(chunks)));
      req.on('error', reject);
    });
  }

  function serveStatic(reqPath, res) {
    const cleanPath = reqPath === '/' ? '/index.html' : reqPath;
    const safeRel = path.normalize(cleanPath).replace(/^(\.\.[/\\])+/, '');
    const fullPath = path.join(PUBLIC_DIR, safeRel);
    if (!fullPath.startsWith(PUBLIC_DIR)) {
      res.writeHead(403);
      return res.end('Forbidden');
    }

    fs.readFile(fullPath, (err, data) => {
      if (err) {
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
        return res.end('Not found');
      }
      const ext = path.extname(fullPath).toLowerCase();
      res.writeHead(200, {
        'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
        'Cache-Control': 'no-store'
      });
      res.end(data);
    });
  }

  const server = http.createServer(async (req, res) => {
    let parsedUrl;
    try {
      parsedUrl = new URL(req.url, 'http://' + (req.headers.host || 'localhost'));
    } catch (_) {
      res.writeHead(400);
      return res.end('Bad Request');
    }

    const pathname = parsedUrl.pathname;

    if (req.method === 'OPTIONS') {
      res.writeHead(204, {
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
        'Access-Control-Allow-Headers': 'Content-Type'
      });
      return res.end();
    }

    if (req.method === 'GET' && pathname === '/stream') {
      res.writeHead(200, {
        'Content-Type': 'multipart/x-mixed-replace; boundary=' + BOUNDARY,
        'Cache-Control': 'no-store, no-cache, must-revalidate',
        'Pragma': 'no-cache',
        'Connection': 'keep-alive',
        'Access-Control-Allow-Origin': '*'
      });
      mjpegClients.add(res);
      if (state.latestFrame) {
        const header = Buffer.from(
          '--' + BOUNDARY + '\r\n' +
          'Content-Type: image/jpeg\r\n' +
          'Content-Length: ' + state.latestFrame.length + '\r\n\r\n',
          'ascii'
        );
        res.write(Buffer.concat([header, state.latestFrame, Buffer.from('\r\n', 'ascii')]));
      }
      req.on('close', () => {
        mjpegClients.delete(res);
      });
      return;
    }

    if (req.method === 'GET' && pathname === '/api/frame.jpg') {
      if (!state.latestFrame) {
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8', 'Cache-Control': 'no-store' });
        return res.end('No frame yet');
      }
      res.writeHead(200, {
        'Content-Type': 'image/jpeg',
        'Content-Length': state.latestFrame.length,
        'Cache-Control': 'no-store',
        'Access-Control-Allow-Origin': '*'
      });
      return res.end(state.latestFrame);
    }

    if (req.method === 'POST' && pathname === '/api/push-frame') {
      try {
        const body = await readBody(req, MAX_UPLOAD_BYTES);
        if (body.length < 4) {
          return sendJson(res, 400, { ok: false, error: 'Empty frame' });
        }
        if (state.mode === 'sim') {
          state.mode = 'usb-bridge';
        }
        pushFrame(body);
        return sendJson(res, 200, { ok: true, bytes: body.length, fps: computeFps() });
      } catch (err) {
        return sendJson(res, 400, { ok: false, error: err.message });
      }
    }

    if (req.method === 'GET' && pathname === '/api/status') {
      const port = server.address() ? server.address().port : 3000;
      const lanUrls = getLanIpv4Addresses().map((ip) => 'http://' + ip + ':' + port);
      const bridgeActive = state.mode === 'usb-bridge' && (Date.now() - state.lastFrameAt < 3000);
      return sendJson(res, 200, {
        mode: state.mode,
        connected: state.mode === 'sony-wifi' ? sonyClient.connected : (state.mode === 'usb-bridge' ? bridgeActive : true),
        cameraIp: state.cameraIp,
        cameraName: state.cameraName,
        recording: state.recording,
        fps: computeFps(),
        hasFrame: !!state.latestFrame,
        frameBytes: state.latestFrame ? state.latestFrame.length : 0,
        mjpegClients: mjpegClients.size,
        lanUrls,
        logs: state.logs.slice(-25)
      });
    }

    if (req.method === 'POST' && pathname === '/api/mode') {
      try {
        const raw = await readBody(req, 64 * 1024);
        const payload = JSON.parse(raw.toString('utf8') || '{}');
        const allowed = ['sim', 'sony-wifi', 'usb-bridge'];
        if (!allowed.includes(payload.mode)) {
          return sendJson(res, 400, { ok: false, error: 'Mode tidak valid' });
        }
        if (state.mode === 'sony-wifi' && payload.mode !== 'sony-wifi') {
          sonyClient.disconnect();
          state.connected = false;
        }
        state.mode = payload.mode;
        addLog('[mode] Beralih ke ' + state.mode);
        return sendJson(res, 200, { ok: true, mode: state.mode });
      } catch (err) {
        return sendJson(res, 400, { ok: false, error: err.message });
      }
    }

    if (req.method === 'POST' && pathname === '/api/camera/discover') {
      try {
        addLog('[ssdp] Memindai kamera Sony di jaringan Wi-Fi...');
        const cameras = await discoverCameras(2500);
        addLog('[ssdp] Ditemukan ' + cameras.length + ' perangkat.');
        return sendJson(res, 200, { ok: true, cameras });
      } catch (err) {
        return sendJson(res, 500, { ok: false, error: err.message });
      }
    }

    if (req.method === 'POST' && pathname === '/api/camera/connect') {
      try {
        const raw = await readBody(req, 64 * 1024);
        const payload = JSON.parse(raw.toString('utf8') || '{}');
        const targetIp = (payload.ip || state.cameraIp || '192.168.122.1').trim();
        state.mode = 'sony-wifi';
        state.cameraIp = targetIp;
        await sonyClient.connect(targetIp, { locationUrl: payload.locationUrl });
        state.connected = sonyClient.connected;
        state.cameraName = sonyClient.cameraName;
        return sendJson(res, 200, {
          ok: true,
          connected: state.connected,
          cameraIp: state.cameraIp,
          cameraName: state.cameraName
        });
      } catch (err) {
        state.connected = false;
        addLog('[error] ' + err.message);
        return sendJson(res, 502, { ok: false, error: err.message, logs: state.logs.slice(-25) });
      }
    }

    if (req.method === 'POST' && pathname === '/api/camera/disconnect') {
      sonyClient.disconnect();
      state.connected = false;
      addLog('[sony] Koneksi kamera diputus.');
      return sendJson(res, 200, { ok: true });
    }

    if (req.method === 'POST' && pathname === '/api/camera/record') {
      if (state.mode === 'sony-wifi' && sonyClient.connected) {
        const r = await sonyClient.triggerRecord();
        state.recording = r.recording;
        return sendJson(res, 200, { ok: r.ok, recording: state.recording });
      }
      state.recording = !state.recording;
      addLog('[rec] ' + (state.recording ? 'REC START' : 'REC STOP') + ' (' + state.mode + ')');
      return sendJson(res, 200, { ok: true, recording: state.recording });
    }

    if (req.method === 'POST' && pathname === '/api/camera/shutter') {
      if (state.mode === 'sony-wifi' && sonyClient.connected) {
        const r = await sonyClient.triggerShutter();
        return sendJson(res, 200, r);
      }
      addLog('[shutter] Snap triggered (' + state.mode + ')');
      return sendJson(res, 200, { ok: true });
    }

    if (req.method === 'GET') {
      return serveStatic(pathname, res);
    }

    res.writeHead(404);
    res.end('Not Found');
  });

  server.on('close', () => {
    sonyClient.disconnect();
    for (const client of mjpegClients) {
      try {
        client.end();
      } catch (_) {}
    }
    mjpegClients.clear();
  });

  return { server, state, pushFrame };
}

if (require.main === module) {
  const port = parseInt(process.env.PORT || '3000', 10);
  const { server } = createMonitorServer();
  server.listen(port, '0.0.0.0', () => {
    const lanIps = getLanIpv4Addresses();
    console.log('======================================================');
    console.log('  ZV-E10 Monitor+ Prototype Server Aktif');
    console.log('======================================================');
    console.log('  Lokal PC          : http://localhost:' + port);
    console.log('  PC USB Bridge     : http://localhost:' + port + '/sender.html');
    if (lanIps.length > 0) {
      for (const ip of lanIps) {
        console.log('  Buka di iPad Mini2: http://' + ip + ':' + port);
      }
    } else {
      console.log('  Buka di iPad Mini2: http://<IP-PC-KAMU>:' + port);
    }
    console.log('======================================================');
    console.log('  Tips iPad Mini 2: Buka link di Safari -> tombol Share');
    console.log('  -> "Add to Home Screen" agar tampil Fullscreen!');
    console.log('======================================================');
  });
}

module.exports = { createMonitorServer, getLanIpv4Addresses };
