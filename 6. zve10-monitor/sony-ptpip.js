'use strict';

const dgram = require('dgram');
const net = require('net');
const http = require('http');
const { EventEmitter } = require('events');

const PTP_PACKET = {
  INIT_COMMAND_REQUEST: 0x00000001,
  INIT_COMMAND_ACK: 0x00000002,
  INIT_EVENT_REQUEST: 0x00000003,
  INIT_EVENT_ACK: 0x00000004,
  INIT_FAIL: 0x00000005,
  OPERATION_REQUEST: 0x00000006,
  OPERATION_RESPONSE: 0x00000007,
  EVENT: 0x00000008,
  START_DATA: 0x00000009,
  DATA: 0x0000000a,
  CANCEL: 0x0000000b,
  END_DATA: 0x0000000c,
  PING: 0x0000000d,
  PONG: 0x0000000e
};

const PTP_OP = {
  OPEN_SESSION: 0x1002,
  CLOSE_SESSION: 0x1003,
  GET_OBJECT: 0x1009,
  SDIO_CONNECT: 0x9201,
  SDIO_GET_EXT_DEVICE_INFO: 0x9202,
  SDIO_CONTROL_DEVICE: 0x9207,
  SDIO_GET_ALL_EXT_DEVICE_PROP_INFO: 0x9209
};

const SONY_PROP = {
  SHUTTER: 0xd2c2,
  MOVIE_REC: 0xd2c8
};

const DEFAULT_GUID = Buffer.from([
  0x5a, 0x56, 0x45, 0x31, 0x30, 0x2d, 0x4d, 0x4f,
  0x4e, 0x49, 0x54, 0x4f, 0x52, 0x2d, 0x30, 0x31
]);

function encodeUtf16LeNull(str) {
  const utf16 = Buffer.from(str, 'utf16le');
  return Buffer.concat([utf16, Buffer.from([0x00, 0x00])]);
}

function buildPtpIpPacket(packetType, payload) {
  const body = payload || Buffer.alloc(0);
  const totalLen = 8 + body.length;
  const buf = Buffer.allocUnsafe(totalLen);
  buf.writeUInt32LE(totalLen, 0);
  buf.writeUInt32LE(packetType >>> 0, 4);
  if (body.length > 0) {
    body.copy(buf, 8);
  }
  return buf;
}

function buildInitCommandRequest(guid, friendlyName, protocolVersion) {
  const nameBuf = encodeUtf16LeNull(friendlyName || 'ZVMonitorPlus');
  const payload = Buffer.allocUnsafe(16 + nameBuf.length + 4);
  const g = guid || DEFAULT_GUID;
  g.copy(payload, 0, 0, 16);
  nameBuf.copy(payload, 16);
  payload.writeUInt32LE(protocolVersion || 0x00010000, 16 + nameBuf.length);
  return buildPtpIpPacket(PTP_PACKET.INIT_COMMAND_REQUEST, payload);
}

function buildInitEventRequest(connectionNumber) {
  const payload = Buffer.allocUnsafe(4);
  payload.writeUInt32LE(connectionNumber >>> 0, 0);
  return buildPtpIpPacket(PTP_PACKET.INIT_EVENT_REQUEST, payload);
}

function buildOperationRequest(opCode, transactionId, params, dataPhaseInfo) {
  const p = params || [];
  const payload = Buffer.allocUnsafe(10 + p.length * 4);
  payload.writeUInt32LE(dataPhaseInfo || 1, 0);
  payload.writeUInt16LE(opCode & 0xffff, 4);
  payload.writeUInt32LE(transactionId >>> 0, 6);
  for (let i = 0; i < p.length; i++) {
    payload.writeUInt32LE(p[i] >>> 0, 10 + i * 4);
  }
  return buildPtpIpPacket(PTP_PACKET.OPERATION_REQUEST, payload);
}

function buildControlDataPackets(transactionId, value16) {
  const startPayload = Buffer.allocUnsafe(12);
  startPayload.writeUInt32LE(transactionId >>> 0, 0);
  startPayload.writeUInt32LE(2, 4);
  startPayload.writeUInt32LE(0, 8);
  const startPacket = buildPtpIpPacket(PTP_PACKET.START_DATA, startPayload);

  const endPayload = Buffer.allocUnsafe(6);
  endPayload.writeUInt32LE(transactionId >>> 0, 0);
  endPayload.writeUInt16LE(value16 & 0xffff, 4);
  const endPacket = buildPtpIpPacket(PTP_PACKET.END_DATA, endPayload);

  return Buffer.concat([startPacket, endPacket]);
}

function extractXmlTag(xml, tagName) {
  const re = new RegExp('<(?:[a-zA-Z0-9_-]+:)?' + tagName + '[^>]*>([^<]+)</(?:[a-zA-Z0-9_-]+:)?' + tagName + '>', 'i');
  const m = xml.match(re);
  return m ? m[1].trim() : null;
}

function parseDeviceDescriptionXml(xml, baseUrl) {
  const friendlyName = extractXmlTag(xml, 'friendlyName') || 'Sony Camera';
  const modelName = extractXmlTag(xml, 'modelName') || 'ZV-E10';
  let liveviewUrl = null;
  let scalarActionUrl = null;

  const lvMatch = xml.match(/https?:\/\/[^<\s"']*liveview[^<\s"']*/i);
  if (lvMatch) {
    liveviewUrl = lvMatch[0].replace(/&amp;/g, '&');
  } else {
    const lvPath = extractXmlTag(xml, 'X_LiveviewURL') || extractXmlTag(xml, 'liveviewURL');
    if (lvPath) {
      try {
        liveviewUrl = new URL(lvPath, baseUrl).toString();
      } catch (_) {}
    }
  }

  const scalarMatch = xml.match(/https?:\/\/[^<\s"']*sony\/camera[^<\s"']*/i);
  if (scalarMatch) {
    scalarActionUrl = scalarMatch[0];
  } else {
    const scalarBase = extractXmlTag(xml, 'X_ScalarWebAPI_ActionList_URL');
    if (scalarBase) {
      scalarActionUrl = scalarBase.replace(/\/$/, '') + '/camera';
    }
  }

  return {
    friendlyName,
    modelName,
    liveviewUrl,
    scalarActionUrl
  };
}

function fetchDeviceDescription(locationUrl, timeoutMs) {
  return new Promise((resolve, reject) => {
    let settled = false;
    const req = http.get(locationUrl, (res) => {
      const chunks = [];
      res.on('data', (chunk) => chunks.push(chunk));
      res.on('end', () => {
        if (settled) return;
        settled = true;
        if (res.statusCode && res.statusCode >= 400) {
          return reject(new Error('HTTP ' + res.statusCode + ' fetching dd.xml'));
        }
        const xml = Buffer.concat(chunks).toString('utf8');
        const parsed = parseDeviceDescriptionXml(xml, locationUrl);
        let ip = null;
        try {
          ip = new URL(locationUrl).hostname;
        } catch (_) {}
        resolve({
          ip,
          locationUrl,
          friendlyName: parsed.friendlyName,
          modelName: parsed.modelName,
          liveviewUrl: parsed.liveviewUrl,
          scalarActionUrl: parsed.scalarActionUrl,
          rawXml: xml
        });
      });
    });

    req.setTimeout(timeoutMs || 2500, () => {
      if (settled) return;
      settled = true;
      req.destroy(new Error('Timeout fetching dd.xml'));
    });

    req.on('error', (err) => {
      if (settled) return;
      settled = true;
      reject(err);
    });
  });
}

function discoverCameras(timeoutMs) {
  const waitMs = timeoutMs || 2500;
  const searchTargets = [
    'urn:schemas-sony-com:service:DigitalImaging:1',
    'urn:schemas-sony-com:service:ScalarWebAPI:1',
    'upnp:rootdevice'
  ];

  return new Promise((resolve) => {
    const foundByLocation = new Map();
    const socket = dgram.createSocket({ type: 'udp4', reuseAddr: true });

    socket.on('message', (msg, rinfo) => {
      const text = msg.toString('utf8');
      const locMatch = text.match(/^LOCATION:\s*(.+)$/im);
      const stMatch = text.match(/^(?:ST|NT):\s*(.+)$/im);
      const loc = locMatch ? locMatch[1].trim() : ('http://' + rinfo.address + ':64321/dd.xml');
      if (!foundByLocation.has(loc)) {
        foundByLocation.set(loc, {
          ip: rinfo.address,
          locationUrl: loc,
          st: stMatch ? stMatch[1].trim() : ''
        });
      }
    });

    socket.on('error', () => {
      // Ignore interface errors during SSDP scan
    });

    socket.bind(0, () => {
      try {
        socket.setBroadcast(true);
      } catch (_) {}

      for (const target of searchTargets) {
        const packet = Buffer.from(
          'M-SEARCH * HTTP/1.1\r\n' +
          'HOST: 239.255.255.250:1900\r\n' +
          'MAN: "ssdp:discover"\r\n' +
          'MX: 2\r\n' +
          'ST: ' + target + '\r\n\r\n',
          'ascii'
        );
        socket.send(packet, 0, packet.length, 1900, '239.255.255.250');
      }
    });

    setTimeout(async () => {
      try {
        socket.close();
      } catch (_) {}

      const entries = Array.from(foundByLocation.values());
      const results = [];
      for (const entry of entries) {
        try {
          const info = await fetchDeviceDescription(entry.locationUrl, 1200);
          results.push(info);
        } catch (_) {
          if (entry.st.toLowerCase().includes('sony')) {
            results.push({
              ip: entry.ip,
              locationUrl: entry.locationUrl,
              friendlyName: 'Sony Camera (' + entry.ip + ')',
              modelName: 'Sony',
              liveviewUrl: 'http://' + entry.ip + ':60152/liveviewstream?%211234%21http%2dget%3a%2a%3aimage%2fjpeg%3a%2a%21%21%21%21%21',
              scalarActionUrl: null
            });
          }
        }
      }
      resolve(results);
    }, waitMs);
  });
}

class SonyLiveViewParser extends EventEmitter {
  constructor() {
    super();
    this.buffer = Buffer.alloc(0);
    this.maxBufferBytes = 4 * 1024 * 1024;
  }

  reset() {
    this.buffer = Buffer.alloc(0);
  }

  push(chunk) {
    if (!chunk || chunk.length === 0) return;
    this.buffer = this.buffer.length === 0 ? Buffer.from(chunk) : Buffer.concat([this.buffer, chunk]);

    if (this.buffer.length > this.maxBufferBytes) {
      this.buffer = this.buffer.slice(this.buffer.length - 512 * 1024);
    }

    while (this.buffer.length >= 136) {
      const syncIdx = this._findHeaderStart(this.buffer);
      if (syncIdx === -1) {
        // Keep last 12 bytes in case header spans chunk boundary
        if (this.buffer.length > 12) {
          this.buffer = this.buffer.slice(this.buffer.length - 12);
        }
        return;
      }

      if (syncIdx > 0) {
        this.buffer = this.buffer.slice(syncIdx);
      }

      if (this.buffer.length < 136) {
        return;
      }

      const payloadType = this.buffer[1];
      const jpegSize = (this.buffer[12] << 16) | (this.buffer[13] << 8) | this.buffer[14];
      const paddingSize = this.buffer[15];
      const totalPacketSize = 136 + jpegSize + paddingSize;

      if (jpegSize <= 0 || jpegSize > 2 * 1024 * 1024) {
        // False sync, advance past start byte and resync
        this.buffer = this.buffer.slice(1);
        continue;
      }

      if (this.buffer.length < totalPacketSize) {
        return;
      }

      if (payloadType === 0x01) {
        const jpeg = Buffer.from(this.buffer.subarray(136, 136 + jpegSize));
        if (jpeg.length >= 4 && jpeg[0] === 0xff && jpeg[1] === 0xd8) {
          this.emit('frame', jpeg);
        }
      }

      this.buffer = this.buffer.slice(totalPacketSize);
    }
  }

  _findHeaderStart(buf) {
    // Sony LiveView packet has:
    // Common header (8 bytes): buf[0] === 0xFF, buf[1] === 0x01 (or 0x02/0x11/0x12)
    // Payload header (128 bytes) starting at offset 8 with magic bytes 0x24 0x35 0x68 0x79 ("$5hy")
    for (let i = 0; i <= buf.length - 12; i++) {
      if (
        buf[i] === 0xff &&
        (buf[i + 1] === 0x01 || buf[i + 1] === 0x02 || buf[i + 1] === 0x11 || buf[i + 1] === 0x12) &&
        buf[i + 8] === 0x24 &&
        buf[i + 9] === 0x35 &&
        buf[i + 10] === 0x68 &&
        buf[i + 11] === 0x79
      ) {
        return i;
      }
    }
    return -1;
  }
}

class SonyPTPIPClient extends EventEmitter {
  constructor() {
    super();
    this.ip = null;
    this.connected = false;
    this.recording = false;
    this.cameraName = 'Sony ZV-E10';
    this.liveviewUrl = null;
    this.scalarActionUrl = null;
    this.cmdSocket = null;
    this.evtSocket = null;
    this.httpReq = null;
    this.pollTimer = null;
    this.txId = 1;
    this.pendingResponses = new Map();
    this.cmdRecvBuf = Buffer.alloc(0);
    this.parser = new SonyLiveViewParser();
    this.logs = [];
    this.disposed = false;

    this.parser.on('frame', (jpeg) => {
      this.emit('frame', jpeg);
    });
  }

  log(msg) {
    const now = new Date();
    const hh = String(now.getHours()).padStart(2, '0');
    const mm = String(now.getMinutes()).padStart(2, '0');
    const ss = String(now.getSeconds()).padStart(2, '0');
    const line = '[' + hh + ':' + mm + ':' + ss + '] ' + msg;
    this.logs.push(line);
    if (this.logs.length > 80) {
      this.logs.shift();
    }
    this.emit('log', line);
  }

  getLogs() {
    return this.logs.slice();
  }

  async connect(ip, options) {
    this.disconnect();
    this.disposed = false;
    this.ip = ip || '192.168.122.1';
    this.txId = 1;
    this.cmdRecvBuf = Buffer.alloc(0);
    this.parser.reset();
    this.logs = [];
    const opts = options || {};

    this.log('Menghubungi Sony camera di ' + this.ip + '...');

    // 1. Try dd.xml discovery on standard Sony ports
    const candidateDdUrls = opts.locationUrl
      ? [opts.locationUrl]
      : [
          'http://' + this.ip + ':64321/dd.xml',
          'http://' + this.ip + ':61000/dd.xml',
          'http://' + this.ip + ':60152/dd.xml'
        ];

    for (const url of candidateDdUrls) {
      try {
        const desc = await fetchDeviceDescription(url, 1500);
        this.cameraName = desc.friendlyName || desc.modelName || 'Sony ZV-E10';
        this.liveviewUrl = desc.liveviewUrl;
        this.scalarActionUrl = desc.scalarActionUrl;
        this.log('dd.xml ditemukan: ' + this.cameraName);
        break;
      } catch (_) {}
    }

    if (!this.liveviewUrl) {
      this.liveviewUrl = 'http://' + this.ip + ':60152/liveviewstream?%211234%21http%2dget%3a%2a%3aimage%2fjpeg%3a%2a%21%21%21%21%21';
    }

    // 2. Attempt PTP/IP handshake on port 15740
    let ptpReady = false;
    try {
      await this._openPtpIpHandshake();
      ptpReady = true;
      this.log('PTP/IP handshake berhasil (port 15740).');
    } catch (err) {
      this.log('PTP/IP info: ' + err.message + ' — mencoba stream HTTP/Scalar...');
    }

    // 3. Try HTTP liveview stream (port 60152 or discovered URL)
    const httpOk = await this._tryHttpLiveView(this.liveviewUrl);
    if (httpOk) {
      this.connected = true;
      this.emit('status', { connected: true, cameraName: this.cameraName });
      return;
    }

    // 4. Fallback to ScalarWebAPI startLiveview if available
    if (this.scalarActionUrl) {
      try {
        const lvUrl = await this._scalarCall('startLiveview', []);
        if (typeof lvUrl === 'string' && lvUrl.startsWith('http')) {
          this.liveviewUrl = lvUrl;
          const scalarStreamOk = await this._tryHttpLiveView(lvUrl);
          if (scalarStreamOk) {
            this.connected = true;
            this.emit('status', { connected: true, cameraName: this.cameraName });
            return;
          }
        }
      } catch (err) {
        this.log('ScalarWebAPI fallback gagal: ' + err.message);
      }
    }

    // 5. Fallback to PTP/IP GetObject(0xFFFFC002) polling if PTP/IP connected
    if (ptpReady) {
      this.log('Menggunakan fallback PTP/IP GetObject(0xFFFFC002) polling...');
      this.connected = true;
      this._startPtpLiveViewPolling();
      this.emit('status', { connected: true, cameraName: this.cameraName });
      return;
    }

    throw new Error('Tidak dapat tersambung ke ZV-E10 di ' + this.ip + '. Pastikan Wi-Fi PC tersambung ke SSID kamera.');
  }

  _openPtpIpHandshake() {
    return new Promise((resolve, reject) => {
      let settled = false;
      const timeout = setTimeout(() => {
        if (!settled) {
          settled = true;
          reject(new Error('Timeout koneksi PTP/IP port 15740'));
        }
      }, 3500);

      const cmdSock = net.createConnection({ host: this.ip, port: 15740 }, async () => {
        try {
          this.cmdSocket = cmdSock;
          cmdSock.setNoDelay(true);
          cmdSock.on('data', (d) => this._onCmdSocketData(d));
          cmdSock.on('error', (err) => {
            if (!this.disposed) this.log('PTP cmd socket error: ' + err.message);
          });
          cmdSock.on('close', () => {
            if (!this.disposed && this.connected) {
              this.log('PTP command socket ditutup kamera.');
            }
          });

          const initAck = await this._sendRawAndWaitPacket(
            cmdSock,
            buildInitCommandRequest(DEFAULT_GUID, 'ZVMonitorPlus', 0x00010000),
            PTP_PACKET.INIT_COMMAND_ACK,
            2500
          );
          const connNum = initAck.length >= 4 ? initAck.readUInt32LE(0) : 1;

          await this._openEventSocket(connNum);

          await this._sendOperation(PTP_OP.OPEN_SESSION, [1]);
          await this._sendOperation(PTP_OP.SDIO_CONNECT, [1, 0, 0]);
          await this._sendOperation(PTP_OP.SDIO_CONNECT, [2, 0, 0]);
          await this._sendOperation(PTP_OP.SDIO_GET_EXT_DEVICE_INFO, [300]);
          await this._sendOperation(PTP_OP.SDIO_CONNECT, [3, 0, 0]);

          if (!settled) {
            settled = true;
            clearTimeout(timeout);
            resolve();
          }
        } catch (err) {
          if (!settled) {
            settled = true;
            clearTimeout(timeout);
            reject(err);
          }
        }
      });

      cmdSock.on('error', (err) => {
        if (!settled) {
          settled = true;
          clearTimeout(timeout);
          reject(err);
        }
      });
    });
  }

  _openEventSocket(connNum) {
    return new Promise((resolve) => {
      const evtSock = net.createConnection({ host: this.ip, port: 15740 }, () => {
        this.evtSocket = evtSock;
        evtSock.setNoDelay(true);
        evtSock.write(buildInitEventRequest(connNum));
        setTimeout(resolve, 120);
      });
      evtSock.on('error', () => resolve());
      setTimeout(resolve, 800);
    });
  }

  _onCmdSocketData(chunk) {
    this.cmdRecvBuf = this.cmdRecvBuf.length === 0 ? Buffer.from(chunk) : Buffer.concat([this.cmdRecvBuf, chunk]);

    while (this.cmdRecvBuf.length >= 8) {
      const pktLen = this.cmdRecvBuf.readUInt32LE(0);
      const pktType = this.cmdRecvBuf.readUInt32LE(4);
      if (pktLen < 8 || pktLen > 8 * 1024 * 1024) {
        this.cmdRecvBuf = Buffer.alloc(0);
        return;
      }
      if (this.cmdRecvBuf.length < pktLen) {
        return;
      }
      const payload = Buffer.from(this.cmdRecvBuf.subarray(8, pktLen));
      this.cmdRecvBuf = this.cmdRecvBuf.slice(pktLen);
      this._handlePtpPacket(pktType, payload);
    }
  }

  _handlePtpPacket(pktType, payload) {
    if (pktType === PTP_PACKET.INIT_COMMAND_ACK || pktType === PTP_PACKET.INIT_FAIL) {
      const waiter = this.pendingResponses.get('init');
      if (waiter) {
        this.pendingResponses.delete('init');
        if (pktType === PTP_PACKET.INIT_FAIL) {
          waiter.reject(new Error('PTP InitCommand ditolak kamera'));
        } else {
          waiter.resolve(payload);
        }
      }
      return;
    }

    if (pktType === PTP_PACKET.START_DATA && payload.length >= 8) {
      const txId = payload.readUInt32LE(0);
      const waiter = this.pendingResponses.get(txId);
      if (waiter) {
        waiter.dataChunks = [];
      }
      return;
    }

    if ((pktType === PTP_PACKET.DATA || pktType === PTP_PACKET.END_DATA) && payload.length >= 4) {
      const txId = payload.readUInt32LE(0);
      const waiter = this.pendingResponses.get(txId);
      if (waiter && payload.length > 4) {
        waiter.dataChunks.push(payload.subarray(4));
      }
      return;
    }

    if (pktType === PTP_PACKET.OPERATION_RESPONSE && payload.length >= 6) {
      const respCode = payload.readUInt16LE(0);
      const txId = payload.readUInt32LE(2);
      const waiter = this.pendingResponses.get(txId);
      if (waiter) {
        this.pendingResponses.delete(txId);
        const data = waiter.dataChunks.length > 0 ? Buffer.concat(waiter.dataChunks) : Buffer.alloc(0);
        waiter.resolve({ respCode, data });
      }
    }
  }

  _sendRawAndWaitPacket(sock, packet, _expectedType, timeoutMs) {
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pendingResponses.delete('init');
        reject(new Error('Timeout menunggu INIT_COMMAND_ACK'));
      }, timeoutMs || 2000);

      this.pendingResponses.set('init', {
        resolve: (payload) => {
          clearTimeout(timer);
          resolve(payload);
        },
        reject: (err) => {
          clearTimeout(timer);
          reject(err);
        }
      });

      sock.write(packet);
    });
  }

  _sendOperation(opCode, params, dataPhaseInfo) {
    if (!this.cmdSocket || this.cmdSocket.destroyed) {
      return Promise.reject(new Error('PTP socket tidak aktif'));
    }
    const txId = this.txId++;
    const packet = buildOperationRequest(opCode, txId, params, dataPhaseInfo || 1);
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pendingResponses.delete(txId);
        reject(new Error('Timeout PTP op 0x' + opCode.toString(16)));
      }, 2500);

      this.pendingResponses.set(txId, {
        dataChunks: [],
        resolve: (res) => {
          clearTimeout(timer);
          resolve(res);
        },
        reject: (err) => {
          clearTimeout(timer);
          reject(err);
        }
      });

      this.cmdSocket.write(packet);
    });
  }

  _tryHttpLiveView(url) {
    return new Promise((resolve) => {
      let resolved = false;
      this.log('Membuka HTTP LiveView: ' + url);

      const req = http.get(url, (res) => {
        if (res.statusCode && res.statusCode >= 400) {
          this.log('HTTP LiveView status ' + res.statusCode);
          if (!resolved) {
            resolved = true;
            resolve(false);
          }
          return;
        }
        this.log('HTTP LiveView stream aktif (' + res.statusCode + ').');
        if (!resolved) {
          resolved = true;
          resolve(true);
        }

        res.on('data', (chunk) => {
          this.parser.push(chunk);
        });
        res.on('end', () => {
          if (!this.disposed) {
            this.log('HTTP LiveView stream selesai.');
          }
        });
      });

      this.httpReq = req;
      req.setTimeout(3000, () => {
        if (!resolved) {
          resolved = true;
          req.destroy();
          resolve(false);
        }
      });
      req.on('error', (err) => {
        this.log('HTTP LiveView error: ' + err.message);
        if (!resolved) {
          resolved = true;
          resolve(false);
        }
      });
    });
  }

  _startPtpLiveViewPolling() {
    if (this.pollTimer) clearInterval(this.pollTimer);
    let busy = false;
    this.pollTimer = setInterval(async () => {
      if (busy || !this.connected || this.disposed) return;
      busy = true;
      try {
        const res = await this._sendOperation(PTP_OP.GET_OBJECT, [0xffffc002], 1);
        if (res.data && res.data.length > 100) {
          const soi = res.data.indexOf(Buffer.from([0xff, 0xd8]));
          if (soi >= 0) {
            this.emit('frame', res.data.subarray(soi));
          }
        }
      } catch (_) {}
      busy = false;
    }, 55);
  }

  async _scalarCall(method, params) {
    if (!this.scalarActionUrl) throw new Error('ScalarWebAPI tidak tersedia');
    const body = JSON.stringify({ method, params: params || [], id: 1, version: '1.0' });
    return new Promise((resolve, reject) => {
      const parsedUrl = new URL(this.scalarActionUrl);
      const req = http.request(
        {
          hostname: parsedUrl.hostname,
          port: parsedUrl.port || 80,
          path: parsedUrl.pathname,
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'Content-Length': Buffer.byteLength(body)
          }
        },
        (res) => {
          const chunks = [];
          res.on('data', (c) => chunks.push(c));
          res.on('end', () => {
            try {
              const json = JSON.parse(Buffer.concat(chunks).toString('utf8'));
              if (json.error) return reject(new Error(JSON.stringify(json.error)));
              resolve(Array.isArray(json.result) ? json.result[0] : json.result);
            } catch (e) {
              reject(e);
            }
          });
        }
      );
      req.setTimeout(2000, () => req.destroy(new Error('ScalarWebAPI timeout')));
      req.on('error', reject);
      req.write(body);
      req.end();
    });
  }

  async _sendSonyControl(propCode) {
    if (this.cmdSocket && !this.cmdSocket.destroyed) {
      const txId = this.txId++;
      const opPacket = buildOperationRequest(PTP_OP.SDIO_CONTROL_DEVICE, txId, [propCode], 2);
      const dataDown = buildControlDataPackets(txId, 2);
      const waitDown = new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          this.pendingResponses.delete(txId);
          reject(new Error('Control down timeout'));
        }, 1500);
        this.pendingResponses.set(txId, {
          dataChunks: [],
          resolve: (r) => {
            clearTimeout(timer);
            resolve(r);
          },
          reject: (e) => {
            clearTimeout(timer);
            reject(e);
          }
        });
      });
      this.cmdSocket.write(Buffer.concat([opPacket, dataDown]));
      await waitDown;

      const txIdUp = this.txId++;
      const upOp = buildOperationRequest(PTP_OP.SDIO_CONTROL_DEVICE, txIdUp, [propCode], 2);
      const dataUp = buildControlDataPackets(txIdUp, 1);
      this.cmdSocket.write(Buffer.concat([upOp, dataUp]));
      return true;
    }
    return false;
  }

  async triggerRecord() {
    this.recording = !this.recording;
    this.log('REC toggle -> ' + (this.recording ? 'START' : 'STOP'));
    try {
      const ok = await this._sendSonyControl(SONY_PROP.MOVIE_REC);
      if (ok) return { ok: true, recording: this.recording };
    } catch (err) {
      this.log('PTP REC error: ' + err.message);
    }

    if (this.scalarActionUrl) {
      try {
        await this._scalarCall(this.recording ? 'startMovieRec' : 'stopMovieRec', []);
        return { ok: true, recording: this.recording };
      } catch (err) {
        this.log('Scalar REC error: ' + err.message);
      }
    }
    return { ok: false, recording: this.recording };
  }

  async triggerShutter() {
    this.log('Shutter trigger');
    try {
      const ok = await this._sendSonyControl(SONY_PROP.SHUTTER);
      if (ok) return { ok: true };
    } catch (err) {
      this.log('PTP Shutter error: ' + err.message);
    }

    if (this.scalarActionUrl) {
      try {
        await this._scalarCall('actTakePicture', []);
        return { ok: true };
      } catch (err) {
        this.log('Scalar Shutter error: ' + err.message);
      }
    }
    return { ok: false };
  }

  disconnect() {
    this.disposed = true;
    this.connected = false;
    this.recording = false;

    if (this.pollTimer) {
      clearInterval(this.pollTimer);
      this.pollTimer = null;
    }
    if (this.httpReq) {
      try {
        this.httpReq.destroy();
      } catch (_) {}
      this.httpReq = null;
    }
    if (this.cmdSocket) {
      try {
        this.cmdSocket.destroy();
      } catch (_) {}
      this.cmdSocket = null;
    }
    if (this.evtSocket) {
      try {
        this.evtSocket.destroy();
      } catch (_) {}
      this.evtSocket = null;
    }
    for (const waiter of this.pendingResponses.values()) {
      try {
        waiter.reject(new Error('Disconnected'));
      } catch (_) {}
    }
    this.pendingResponses.clear();
  }
}

module.exports = {
  PTP_PACKET,
  PTP_OP,
  SONY_PROP,
  discoverCameras,
  fetchDeviceDescription,
  parseDeviceDescriptionXml,
  SonyLiveViewParser,
  SonyPTPIPClient,
  buildPtpIpPacket,
  buildInitCommandRequest,
  buildOperationRequest
};
