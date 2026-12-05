(function () {
  'use strict';

  /* =========================================================
     Strictly ES5 for Safari iOS 12 (iPad Mini 2) Compatibility
     ========================================================= */

  var PRESETS = {
    raw:      { label: 'Raw',      exp: 0,   con: 0,   sat: 100, temp: 0,   tint: 0,  gamma: 1.0,  lift: 0,   gain: 1.0,  sCurve: 0.0 },
    natural:  { label: 'Natural',  exp: 0,   con: 6,   sat: 108, temp: 0,   tint: 0,  gamma: 0.96, lift: 0,   gain: 1.03, sCurve: 0.12 },
    slog2:    { label: 'S-Log2',   exp: 12,  con: 28,  sat: 138, temp: 2,   tint: 0,  gamma: 0.82, lift: -14, gain: 1.28, sCurve: 0.35 },
    slog3:    { label: 'S-Log3',   exp: 16,  con: 34,  sat: 148, temp: 2,   tint: 0,  gamma: 0.78, lift: -18, gain: 1.35, sCurve: 0.42 },
    hlg:      { label: 'HLG 709',  exp: 4,   con: 18,  sat: 122, temp: 0,   tint: 0,  gamma: 0.88, lift: -6,  gain: 1.15, sCurve: 0.25 },
    fixsunny: { label: 'FixSunny', exp: -8,  con: -14, sat: 94,  temp: 8,   tint: 10, gamma: 1.14, lift: 4,   gain: 0.96, sCurve: -0.10 },
    warm:     { label: 'WarmCine', exp: 2,   con: 16,  sat: 112, temp: 16,  tint: -4, gamma: 0.94, lift: -4,  gain: 1.08, sCurve: 0.22 }
  };

  var state = {
    mode: 'sim',
    simFeed: 'normal',
    connected: true,
    recording: false,
    recStartAt: 0,
    hudHidden: false,
    activeDrawer: null,

    // Color & LUT
    preset: 'natural',
    lutMix: 100,
    exp: 0,
    con: 6,
    sat: 108,
    temp: 0,
    tint: 0,
    cubeLut: null,
    cubeName: '',

    // Tools
    peaking: 'off',
    peakThresh: 38,
    zebra: 0,
    falseColor: false,
    showHist: true,
    procWidth: 640,

    // Guides
    aspect: 'off',
    maskAlpha: 60,
    grid: '3x3',
    mirrorH: false,
    flipV: false,

    // Zoom & Freeze
    zoom2x: false,
    panX: 0,
    panY: 0,
    frozen: false,
    frozenImage: null,

    // Runtime stats
    renderFps: 0,
    frameCounter: 0,
    fpsLastAt: Date.now(),
    streamFps: 0,
    hasRemoteFrame: false,
    lanUrls: []
  };

  var lutR = new Uint8Array(256);
  var lutG = new Uint8Array(256);
  var lutB = new Uint8Array(256);
  var histBins = new Int32Array(64);

  // DOM References
  var appEl = document.getElementById('app');
  var viewportEl = document.getElementById('viewport');
  var displayCanvas = document.getElementById('displayCanvas');
  var displayCtx = displayCanvas.getContext('2d');
  var histCanvas = document.getElementById('histCanvas');
  var histCtx = histCanvas.getContext('2d');
  var histBox = document.getElementById('histBox');
  var ireLegend = document.getElementById('ireLegend');
  var mjpegSource = document.getElementById('mjpegSource');

  var sourceLabel = document.getElementById('sourceLabel');
  var statusDot = document.getElementById('statusDot');
  var fpsBadge = document.getElementById('fpsBadge');
  var resBadge = document.getElementById('resBadge');
  var lutBadge = document.getElementById('lutBadge');
  var zoomBadge = document.getElementById('zoomBadge');
  var freezeBadge = document.getElementById('freezeBadge');
  var recIndicator = document.getElementById('recIndicator');
  var timecodeText = document.getElementById('timecodeText');
  var streamNotice = document.getElementById('streamNotice');
  var streamNoticeTitle = document.getElementById('streamNoticeTitle');
  var streamNoticeSub = document.getElementById('streamNoticeSub');

  var btnZoom = document.getElementById('btnZoom');
  var btnSnap = document.getElementById('btnSnap');
  var btnRec = document.getElementById('btnRec');
  var recBtnTxt = document.getElementById('recBtnTxt');

  var drawerOverlay = document.getElementById('drawerOverlay');
  var drawerTitle = document.getElementById('drawerTitle');
  var btnCloseDrawer = document.getElementById('btnCloseDrawer');

  // Offscreen processing & simulator canvases
  var procCanvas = document.createElement('canvas');
  var procCtx = procCanvas.getContext('2d');
  var simCanvas = document.createElement('canvas');
  var simCtx = simCanvas.getContext('2d');
  var freezeCanvas = document.createElement('canvas');
  var freezeCtx = freezeCanvas.getContext('2d');

  // Fallback polling image for Safari if MJPEG stalls
  var pollImg = new Image();
  var pollBusy = false;
  var usePollFallback = false;
  var lastMjpegTick = 0;

  function clampByte(v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return v | 0;
  }

  function xhrJson(method, url, bodyObj, callback) {
    var xhr = new XMLHttpRequest();
    xhr.open(method, url, true);
    if (bodyObj !== null && bodyObj !== undefined) {
      xhr.setRequestHeader('Content-Type', 'application/json');
    }
    xhr.onreadystatechange = function () {
      if (xhr.readyState !== 4) return;
      var data = null;
      try {
        data = JSON.parse(xhr.responseText || '{}');
      } catch (e) {
        data = { ok: false, error: 'JSON parse error' };
      }
      if (callback) callback(xhr.status, data);
    };
    xhr.onerror = function () {
      if (callback) callback(0, { ok: false, error: 'Network error' });
    };
    xhr.send(bodyObj ? JSON.stringify(bodyObj) : null);
  }

  function rebuild1DLut() {
    var preset = PRESETS[state.preset] || PRESETS.natural;
    var mix = state.lutMix / 100;

    var expGain = Math.pow(2, (state.exp / 50));
    var conFactor = (state.con + 100) / 100;
    var gamma = 1 + (preset.gamma - 1) * mix;
    var lift = preset.lift * mix;
    var gain = 1 + (preset.gain - 1) * mix;
    var sCurve = preset.sCurve * mix;

    var tempShiftR = state.temp * 0.9;
    var tempShiftB = -state.temp * 0.9;
    var tintShiftG = -state.tint * 0.7;
    var tintShiftRB = state.tint * 0.35;

    for (var i = 0; i < 256; i++) {
      var x = i / 255;
      // Lift + Gain + Exposure
      x = (x + lift / 255) * gain * expGain;
      if (x < 0) x = 0;
      if (x > 1.5) x = 1.5;

      // Gamma curve
      x = Math.pow(Math.min(x, 1), gamma);

      // S-Curve rolloff
      if (sCurve !== 0) {
        var s = x * x * (3 - 2 * x);
        x = x + (s - x) * sCurve;
      }

      // Contrast around mid-grey 0.5
      x = (x - 0.5) * conFactor + 0.5;

      var base255 = x * 255;
      lutR[i] = clampByte(base255 + tempShiftR + tintShiftRB);
      lutG[i] = clampByte(base255 + tintShiftG);
      lutB[i] = clampByte(base255 + tempShiftB + tintShiftRB);
    }

    var badgeText = state.cubeLut ? ('3D: ' + state.cubeName) : preset.label;
    lutBadge.textContent = badgeText;
  }

  function parseCubeFile(text, fileName) {
    var lines = text.split(/\r?\n/);
    var size = 0;
    var table = [];
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim();
      if (!line || line.charAt(0) === '#') continue;
      if (line.indexOf('LUT_3D_SIZE') === 0) {
        var parts = line.split(/\s+/);
        size = parseInt(parts[1], 10);
        continue;
      }
      if (/^[A-Za-z_]/.test(line)) continue;
      var nums = line.split(/\s+/);
      if (nums.length >= 3) {
        var r = parseFloat(nums[0]);
        var g = parseFloat(nums[1]);
        var b = parseFloat(nums[2]);
        if (!isNaN(r) && !isNaN(g) && !isNaN(b)) {
          table.push(clampByte(r * 255));
          table.push(clampByte(g * 255));
          table.push(clampByte(b * 255));
        }
      }
    }

    if (size >= 2 && table.length >= size * size * size * 3) {
      state.cubeLut = {
        size: size,
        data: new Uint8Array(table)
      };
      state.cubeName = fileName.replace(/\.cube$/i, '').slice(0, 14);
      document.getElementById('cubeFileName').textContent = fileName;
      document.getElementById('btnClearCube').style.display = 'inline-block';
      rebuild1DLut();
    } else {
      alert('Format .cube tidak valid atau ukuran LUT tidak sesuai.');
    }
  }

  /* =========================================================
     Built-in Cinema Simulator (for immediate Monitor+ test)
     ========================================================= */
  function drawSimulatorScene(w, h, nowMs) {
    if (simCanvas.width !== w || simCanvas.height !== h) {
      simCanvas.width = w;
      simCanvas.height = h;
    }
    var ctx = simCtx;
    var t = nowMs * 0.001;

    // 1. Studio backdrop gradient
    var bg = ctx.createLinearGradient(0, 0, w, h);
    bg.addColorStop(0, '#141923');
    bg.addColorStop(0.55, '#212b38');
    bg.addColorStop(1, '#101318');
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, w, h);

    // Subtle soft studio rim light
    var rim = ctx.createRadialGradient(w * 0.25, h * 0.28, w * 0.02, w * 0.25, h * 0.28, w * 0.45);
    rim.addColorStop(0, 'rgba(65, 130, 210, 0.35)');
    rim.addColorStop(1, 'rgba(0, 0, 0, 0)');
    ctx.fillStyle = rim;
    ctx.fillRect(0, 0, w, h);

    // Bright specular window highlight on right (triggers Zebra 85/95%)
    var winX = w * 0.72;
    var winY = h * 0.10;
    var winW = w * 0.21;
    var winH = h * 0.26;
    var winGrad = ctx.createLinearGradient(winX, winY, winX, winY + winH);
    winGrad.addColorStop(0, '#ffffff');
    winGrad.addColorStop(0.6, '#f6f3e8');
    winGrad.addColorStop(1, '#c8d2de');
    ctx.fillStyle = winGrad;
    ctx.fillRect(winX, winY, winW, winH);

    // Window mullions (sharp edges for Focus Peaking)
    ctx.strokeStyle = '#20242c';
    ctx.lineWidth = Math.max(2, w * 0.006);
    ctx.strokeRect(winX, winY, winW, winH);
    ctx.beginPath();
    ctx.moveTo(winX + winW * 0.5, winY);
    ctx.lineTo(winX + winW * 0.5, winY + winH);
    ctx.moveTo(winX, winY + winH * 0.5);
    ctx.lineTo(winX + winW, winY + winH * 0.5);
    ctx.stroke();

    // 2. Portrait Subject (Skin tone reference ~55 IRE + motion)
    var bobY = Math.sin(t * 1.4) * (h * 0.012);
    var cx = w * 0.44;
    var cy = h * 0.45 + bobY;
    var headR = h * 0.135;

    // Shoulders / Shirt
    ctx.fillStyle = '#2d3a4b';
    ctx.beginPath();
    ctx.ellipse(cx, cy + headR * 2.15, headR * 1.85, headR * 1.25, 0, Math.PI, Math.PI * 2);
    ctx.fill();

    // Neck
    ctx.fillStyle = '#cfa07e';
    ctx.fillRect(cx - headR * 0.28, cy + headR * 0.68, headR * 0.56, headR * 0.55);

    // Head with natural skin tone gradient
    var skinGrad = ctx.createRadialGradient(
      cx - headR * 0.28, cy - headR * 0.22, headR * 0.1,
      cx, cy, headR * 1.05
    );
    skinGrad.addColorStop(0, '#f1c6a5');
    skinGrad.addColorStop(0.65, '#d9a47f');
    skinGrad.addColorStop(1, '#a97455');
    ctx.fillStyle = skinGrad;
    ctx.beginPath();
    ctx.arc(cx, cy, headR, 0, Math.PI * 2);
    ctx.fill();

    // Hair & Eyes (crisp detail for peaking)
    ctx.fillStyle = '#1b1c22';
    ctx.beginPath();
    ctx.arc(cx, cy - headR * 0.18, headR * 1.02, Math.PI * 1.02, Math.PI * 1.98);
    ctx.fill();

    ctx.fillStyle = '#1d1f26';
    ctx.beginPath();
    ctx.arc(cx - headR * 0.34, cy - headR * 0.04, headR * 0.09, 0, Math.PI * 2);
    ctx.arc(cx + headR * 0.34, cy - headR * 0.04, headR * 0.09, 0, Math.PI * 2);
    ctx.fill();

    // Eye catchlights
    ctx.fillStyle = '#ffffff';
    ctx.beginPath();
    ctx.arc(cx - headR * 0.31, cy - headR * 0.07, headR * 0.03, 0, Math.PI * 2);
    ctx.arc(cx + headR * 0.37, cy - headR * 0.07, headR * 0.03, 0, Math.PI * 2);
    ctx.fill();

    // 3. Focus Siemens Star Chart (bottom-right) for Focus Peaking verification
    var starX = w * 0.83;
    var starY = h * 0.68;
    var starR = h * 0.14;
    ctx.save();
    ctx.translate(starX, starY);
    ctx.fillStyle = '#e8ecf2';
    ctx.beginPath();
    ctx.arc(0, 0, starR, 0, Math.PI * 2);
    ctx.fill();
    var spokes = 16;
    for (var s = 0; s < spokes; s += 2) {
      var a1 = (s / spokes) * Math.PI * 2 + t * 0.25;
      var a2 = ((s + 1) / spokes) * Math.PI * 2 + t * 0.25;
      ctx.fillStyle = '#14161b';
      ctx.beginPath();
      ctx.moveTo(0, 0);
      ctx.arc(0, 0, starR * 0.92, a1, a2);
      ctx.closePath();
      ctx.fill();
    }
    ctx.restore();

    // 4. Mini 12-patch Color Checker (bottom-left)
    var patches = [
      '#c84b44', '#e08b44', '#e8c948', '#54a85d', '#3e8ed0', '#8d5fd3',
      '#e6b99c', '#ffffff', '#b8bec7', '#7b828c', '#454a54', '#14161b'
    ];
    var pw = Math.max(12, Math.floor(w * 0.032));
    var ph = Math.max(10, Math.floor(h * 0.045));
    var startX = Math.floor(w * 0.06);
    var startY = Math.floor(h * 0.72);
    for (var p = 0; p < patches.length; p++) {
      var col = p % 6;
      var row = Math.floor(p / 6);
      ctx.fillStyle = patches[p];
      ctx.fillRect(startX + col * (pw + 2), startY + row * (ph + 2), pw, ph);
    }

    // Badge label inside simulator frame
    ctx.fillStyle = 'rgba(255,255,255,0.65)';
    ctx.font = Math.max(10, Math.floor(h * 0.032)) + 'px monospace';
    ctx.fillText('ZV-E10 SIM // ' + state.simFeed.toUpperCase(), Math.floor(w * 0.05), Math.floor(h * 0.11));

    // Apply optional S-Log3 Flat or Sunny Cast degradation BEFORE user LUT runs
    if (state.simFeed === 'slog3' || state.simFeed === 'sunny') {
      var simImg = ctx.getImageData(0, 0, w, h);
      var d = simImg.data;
      if (state.simFeed === 'slog3') {
        for (var i = 0; i < d.length; i += 4) {
          var l = (d[i] * 77 + d[i + 1] * 150 + d[i + 2] * 29) >> 8;
          // Desaturate + lift blacks + compress highlights to look like raw S-Log3
          d[i]     = clampByte(34 + (d[i] * 0.42 + l * 0.58) * 0.62);
          d[i + 1] = clampByte(34 + (d[i + 1] * 0.42 + l * 0.58) * 0.62);
          d[i + 2] = clampByte(35 + (d[i + 2] * 0.42 + l * 0.58) * 0.62);
        }
      } else if (state.simFeed === 'sunny') {
        for (var j = 0; j < d.length; j += 4) {
          // Simulates Sony Sunny Weather LCD harsh contrast + slight cool/green cast
          d[j]     = clampByte((d[j] - 128) * 1.24 + 122);
          d[j + 1] = clampByte((d[j + 1] - 128) * 1.26 + 136);
          d[j + 2] = clampByte((d[j + 2] - 128) * 1.24 + 134);
        }
      }
      ctx.putImageData(simImg, 0, 0);
    }

    return simCanvas;
  }

  /* =========================================================
     Pixel Grading + Peaking + Zebra + False Color + Histogram
     ========================================================= */
  function sampleCube3D(r, g, b, cube) {
    var sz = cube.size;
    var data = cube.data;
    var maxIdx = sz - 1;
    var ri = Math.round((r / 255) * maxIdx);
    var gi = Math.round((g / 255) * maxIdx);
    var bi = Math.round((b / 255) * maxIdx);
    var idx = ((bi * sz + gi) * sz + ri) * 3;
    return [data[idx], data[idx + 1], data[idx + 2]];
  }

  function processFrame(sourceElem, w, h, nowMs) {
    if (procCanvas.width !== w || procCanvas.height !== h) {
      procCanvas.width = w;
      procCanvas.height = h;
      resBadge.textContent = w + 'x' + h;
    }

    procCtx.drawImage(sourceElem, 0, 0, w, h);
    var imgData = procCtx.getImageData(0, 0, w, h);
    var data = imgData.data;
    var len = data.length;

    // Clear histogram bins
    for (var b = 0; b < 64; b++) histBins[b] = 0;

    var satF = state.sat / 100;
    var useCube = !!state.cubeLut;
    var mix = state.lutMix / 100;
    var zebraMin = state.zebra > 0 ? Math.round((state.zebra / 100) * 255) : 999;
    var zebraPhase = ((nowMs / 70) | 0) & 7;
    var falseColor = state.falseColor;

    // Store raw luma if Focus Peaking is active
    var doPeak = state.peaking !== 'off';
    var lumaBuf = doPeak ? new Uint8Array(w * h) : null;

    var pIdx = 0;
    for (var i = 0; i < len; i += 4) {
      var r = lutR[data[i]];
      var g = lutG[data[i + 1]];
      var bVal = lutB[data[i + 2]];

      if (useCube && mix > 0) {
        var mapped = sampleCube3D(r, g, bVal, state.cubeLut);
        if (mix >= 0.99) {
          r = mapped[0];
          g = mapped[1];
          bVal = mapped[2];
        } else {
          r = clampByte(r + (mapped[0] - r) * mix);
          g = clampByte(g + (mapped[1] - g) * mix);
          bVal = clampByte(bVal + (mapped[2] - bVal) * mix);
        }
      }

      // Saturation adjustment around Rec.709 luma
      var luma = (r * 77 + g * 150 + bVal * 29) >> 8;
      if (satF !== 1) {
        r = clampByte(luma + (r - luma) * satF);
        g = clampByte(luma + (g - luma) * satF);
        bVal = clampByte(luma + (bVal - luma) * satF);
        luma = (r * 77 + g * 150 + bVal * 29) >> 8;
      }

      if (doPeak) {
        lumaBuf[pIdx] = luma;
      }

      histBins[luma >> 2]++;

      if (falseColor) {
        var ire = (luma * 100) / 255;
        if (ire >= 92) {
          r = 255; g = 42; bVal = 42;
        } else if (ire >= 70) {
          r = 255; g = 224; bVal = 51;
        } else if (ire >= 52 && ire <= 58) {
          r = 255; g = 136; bVal = 184;
        } else if (ire >= 42 && ire <= 48) {
          r = 138; g = 143; bVal = 152;
        } else if (ire <= 10) {
          r = 45; g = 125; bVal = 255;
        } else {
          r = luma; g = luma; bVal = luma;
        }
      } else if (luma >= zebraMin) {
        var x = pIdx % w;
        var y = (pIdx / w) | 0;
        if (((x + y + zebraPhase) & 7) < 3) {
          r = 255; g = 60; bVal = 48;
        }
      }

      data[i] = r;
      data[i + 1] = g;
      data[i + 2] = bVal;
      pIdx++;
    }

    // Focus Peaking edge pass
    if (doPeak && lumaBuf) {
      var thr = state.peakThresh * 2;
      var pkR = 255, pkG = 48, pkB = 48;
      if (state.peaking === 'green') { pkR = 52; pkG = 235; pkB = 95; }
      if (state.peaking === 'yellow') { pkR = 255; pkG = 220; pkB = 45; }

      for (var py = 1; py < h - 1; py++) {
        var rowOff = py * w;
        for (var px = 1; px < w - 1; px++) {
          var idx = rowOff + px;
          var gx = lumaBuf[idx + 1] - lumaBuf[idx - 1];
          var gy = lumaBuf[idx + w] - lumaBuf[idx - w];
          var grad = (gx < 0 ? -gx : gx) + (gy < 0 ? -gy : gy);
          if (grad > thr) {
            var di = idx * 4;
            data[di] = pkR;
            data[di + 1] = pkG;
            data[di + 2] = pkB;
          }
        }
      }
    }

    procCtx.putImageData(imgData, 0, 0);
  }

  function drawHistogram() {
    if (!state.showHist) return;
    var w = histCanvas.width;
    var h = histCanvas.height;
    histCtx.clearRect(0, 0, w, h);

    var maxVal = 1;
    for (var i = 1; i < 63; i++) {
      if (histBins[i] > maxVal) maxVal = histBins[i];
    }

    histCtx.fillStyle = 'rgba(235, 240, 248, 0.85)';
    var barW = w / 64;
    for (var j = 0; j < 64; j++) {
      var bh = Math.min(h - 4, Math.round((histBins[j] / maxVal) * (h - 6)));
      if (j >= 58) {
        histCtx.fillStyle = '#ff453a';
      } else if (j <= 4) {
        histCtx.fillStyle = '#409cff';
      } else {
        histCtx.fillStyle = 'rgba(235, 240, 248, 0.82)';
      }
      histCtx.fillRect(j * barW, h - bh, Math.max(1, barW - 0.3), bh);
    }
  }

  function drawGuidesOverlay(ctx, dx, dy, dw, dh) {
    // Grid lines inside video rect
    if (state.grid !== 'off') {
      ctx.save();
      ctx.strokeStyle = 'rgba(255, 255, 255, 0.32)';
      ctx.lineWidth = 1;
      ctx.beginPath();
      if (state.grid === '3x3') {
        ctx.moveTo(dx + dw / 3, dy);
        ctx.lineTo(dx + dw / 3, dy + dh);
        ctx.moveTo(dx + (dw * 2) / 3, dy);
        ctx.lineTo(dx + (dw * 2) / 3, dy + dh);
        ctx.moveTo(dx, dy + dh / 3);
        ctx.lineTo(dx + dw, dy + dh / 3);
        ctx.moveTo(dx, dy + (dh * 2) / 3);
        ctx.lineTo(dx + dw, dy + (dh * 2) / 3);
      } else if (state.grid === 'cross') {
        var cx = dx + dw * 0.5;
        var cy = dy + dh * 0.5;
        ctx.moveTo(cx - 24, cy);
        ctx.lineTo(cx + 24, cy);
        ctx.moveTo(cx, cy - 24);
        ctx.lineTo(cx, cy + 24);
      } else if (state.grid === 'diag') {
        ctx.moveTo(dx, dy);
        ctx.lineTo(dx + dw, dy + dh);
        ctx.moveTo(dx + dw, dy);
        ctx.lineTo(dx, dy + dh);
      }
      ctx.stroke();
      ctx.restore();
    }

    // Aspect Ratio Frame Guide
    if (state.aspect !== 'off') {
      var targetRatio = 16 / 9;
      if (state.aspect === '9:16') targetRatio = 9 / 16;
      else if (state.aspect === '4:5') targetRatio = 4 / 5;
      else if (state.aspect === '2.39:1') targetRatio = 2.39;

      var fw = dw;
      var fh = fw / targetRatio;
      if (fh > dh) {
        fh = dh;
        fw = fh * targetRatio;
      }
      var fx = dx + (dw - fw) * 0.5;
      var fy = dy + (dh - fh) * 0.5;

      var alpha = state.maskAlpha / 100;
      ctx.save();
      ctx.fillStyle = 'rgba(0, 0, 0, ' + alpha + ')';
      // Top / Bottom / Left / Right matte
      if (fy > dy) ctx.fillRect(dx, dy, dw, fy - dy);
      if (fy + fh < dy + dh) ctx.fillRect(dx, fy + fh, dw, (dy + dh) - (fy + fh));
      if (fx > dx) ctx.fillRect(dx, fy, fx - dx, fh);
      if (fx + fw < dx + dw) ctx.fillRect(fx + fw, fy, (dx + dw) - (fx + fw), fh);

      ctx.strokeStyle = 'rgba(245, 166, 35, 0.9)';
      ctx.lineWidth = 1.5;
      ctx.strokeRect(fx, fy, fw, fh);

      ctx.fillStyle = 'rgba(245, 166, 35, 0.95)';
      ctx.font = 'bold 11px sans-serif';
      ctx.fillText(state.aspect, fx + 6, fy + 15);
      ctx.restore();
    }
  }

  /* =========================================================
     Main Render Loop
     ========================================================= */
  function resizeDisplayCanvas() {
    var w = viewportEl.clientWidth || window.innerWidth;
    var h = viewportEl.clientHeight || window.innerHeight;
    if (displayCanvas.width !== w || displayCanvas.height !== h) {
      displayCanvas.width = w;
      displayCanvas.height = h;
    }
  }

  function updateTimecode(nowMs) {
    if (!state.recording) {
      timecodeText.textContent = '00:00:00';
      return;
    }
    var elapsed = Math.floor((nowMs - state.recStartAt) / 1000);
    if (elapsed < 0) elapsed = 0;
    var hh = Math.floor(elapsed / 3600);
    var mm = Math.floor((elapsed % 3600) / 60);
    var ss = elapsed % 60;
    timecodeText.textContent =
      (hh < 10 ? '0' + hh : '' + hh) + ':' +
      (mm < 10 ? '0' + mm : '' + mm) + ':' +
      (ss < 10 ? '0' + ss : '' + ss);
  }

  function renderTick() {
    var nowMs = Date.now();
    resizeDisplayCanvas();

    var cw = displayCanvas.width;
    var ch = displayCanvas.height;
    var pw = state.procWidth;
    var ph = Math.round((pw * 9) / 16);

    var sourceReady = false;
    var sourceElem = null;

    if (state.frozen) {
      sourceElem = freezeCanvas;
      sourceReady = freezeCanvas.width > 0;
    } else if (state.mode === 'sim') {
      sourceElem = drawSimulatorScene(pw, ph, nowMs);
      sourceReady = true;
      streamNotice.style.display = 'none';
    } else {
      var activeImg = usePollFallback ? pollImg : mjpegSource;
      if (activeImg && activeImg.complete && activeImg.naturalWidth > 0) {
        var ratio = activeImg.naturalHeight / activeImg.naturalWidth;
        ph = Math.max(120, Math.round(pw * ratio));
        sourceElem = activeImg;
        sourceReady = true;
        streamNotice.style.display = 'none';
      } else {
        streamNotice.style.display = 'block';
        if (state.mode === 'sony-wifi') {
          streamNoticeTitle.textContent = 'Menunggu LiveView Sony ZV-E10...';
          streamNoticeSub.textContent = 'Pastikan PC terhubung ke Wi-Fi ZV-E10 lalu tekan Connect di tab Source.';
        } else {
          streamNoticeTitle.textContent = 'Menunggu Stream PC USB Bridge...';
          streamNoticeSub.textContent = 'Buka /sender.html di Chrome PC dengan ZV-E10 mode USB Streaming.';
        }
      }
    }

    displayCtx.fillStyle = '#050608';
    displayCtx.fillRect(0, 0, cw, ch);

    if (sourceReady && sourceElem) {
      if (!state.frozen) {
        processFrame(sourceElem, pw, ph, nowMs);
      }
      drawHistogram();

      // Fit processed frame into viewport canvas
      var scale = Math.min(cw / pw, ch / ph);
      var dw = pw * scale;
      var dh = ph * scale;
      var dx = (cw - dw) * 0.5;
      var dy = (ch - dh) * 0.5;

      displayCtx.save();
      if (state.zoom2x) {
        var zcx = cw * 0.5 + state.panX;
        var zcy = ch * 0.5 + state.panY;
        displayCtx.translate(zcx, zcy);
        displayCtx.scale(2, 2);
        displayCtx.translate(-cw * 0.5, -ch * 0.5);
      }

      if (state.mirrorH || state.flipV) {
        displayCtx.translate(cw * 0.5, ch * 0.5);
        displayCtx.scale(state.mirrorH ? -1 : 1, state.flipV ? -1 : 1);
        displayCtx.translate(-cw * 0.5, -ch * 0.5);
      }

      displayCtx.drawImage(procCanvas, dx, dy, dw, dh);
      displayCtx.restore();

      drawGuidesOverlay(displayCtx, dx, dy, dw, dh);
    }

    state.frameCounter++;
    if (nowMs - state.fpsLastAt >= 1000) {
      state.renderFps = state.frameCounter;
      state.frameCounter = 0;
      state.fpsLastAt = nowMs;
      var shownFps = state.mode === 'sim' ? state.renderFps : (state.streamFps || state.renderFps);
      fpsBadge.textContent = shownFps + ' FPS';
    }

    updateTimecode(nowMs);
    window.requestAnimationFrame(renderTick);
  }

  /* =========================================================
     MJPEG + Safari Fallback Stream Management
     ========================================================= */
  function attachStream() {
    if (state.mode === 'sim') {
      mjpegSource.removeAttribute('src');
      return;
    }
    usePollFallback = false;
    lastMjpegTick = Date.now();
    mjpegSource.src = '/stream?t=' + Date.now();
  }

  mjpegSource.onerror = function () {
    if (state.mode !== 'sim') {
      usePollFallback = true;
    }
  };

  setInterval(function () {
    if (state.mode === 'sim' || state.frozen) return;
    if (usePollFallback && !pollBusy && state.hasRemoteFrame) {
      pollBusy = true;
      pollImg.onload = function () { pollBusy = false; };
      pollImg.onerror = function () { pollBusy = false; };
      pollImg.src = '/api/frame.jpg?t=' + Date.now();
    }
  }, 50);

  function pollServerStatus() {
    xhrJson('GET', '/api/status', null, function (statusCode, data) {
      if (statusCode !== 200 || !data) return;
      state.streamFps = data.fps || 0;
      state.hasRemoteFrame = !!data.hasFrame;
      state.lanUrls = data.lanUrls || [];

      if (data.mode && data.mode !== state.mode) {
        var prev = state.mode;
        state.mode = data.mode;
        syncSourceUi();
        if (prev === 'sim' && state.mode !== 'sim') {
          attachStream();
        }
      }

      if (state.mode === 'sim') {
        sourceLabel.textContent = 'SIMULATOR';
        statusDot.className = 'status-dot dot-ok';
      } else if (state.mode === 'sony-wifi') {
        sourceLabel.textContent = data.connected ? (data.cameraName || 'ZV-E10') : 'ZV-E10 (OFF)';
        statusDot.className = 'status-dot ' + (data.connected ? 'dot-ok' : 'dot-wait');
      } else {
        sourceLabel.textContent = data.connected ? 'USB BRIDGE' : 'USB (WAIT)';
        statusDot.className = 'status-dot ' + (data.connected ? 'dot-ok' : 'dot-wait');
      }

      if (data.lanUrls && data.lanUrls.length > 0) {
        document.getElementById('bridgeUrlBox').textContent = data.lanUrls[0] + '/sender.html';
      }
      if (data.logs) {
        document.getElementById('serverLogs').textContent = data.logs.join('\n');
      }
    });
  }

  /* =========================================================
     UI Wiring & Interactions
     ========================================================= */
  function setActiveChip(containerId, attrName, value) {
    var container = document.getElementById(containerId);
    if (!container) return;
    var btns = container.getElementsByTagName('button');
    for (var i = 0; i < btns.length; i++) {
      var v = btns[i].getAttribute(attrName);
      if (v === String(value)) {
        btns[i].className = 'chip-btn chip-active';
      } else {
        btns[i].className = 'chip-btn';
      }
    }
  }

  function syncSourceUi() {
    setActiveChip('sourceModeGrid', 'data-mode', state.mode);
    document.getElementById('src-sim-box').style.display = state.mode === 'sim' ? 'block' : 'none';
    document.getElementById('src-wifi-box').style.display = state.mode === 'sony-wifi' ? 'block' : 'none';
    document.getElementById('src-usb-box').style.display = state.mode === 'usb-bridge' ? 'block' : 'none';
  }

  function openDrawer(name) {
    state.activeDrawer = name;
    var titles = {
      color: 'Color Grading & LUT',
      tools: 'Focus, Exposure & Performa',
      guides: 'Frame Guides & Orientasi',
      source: 'Sumber Video & Koneksi ZV-E10'
    };
    drawerTitle.textContent = titles[name] || 'Menu';
    var panels = ['color', 'tools', 'guides', 'source'];
    for (var i = 0; i < panels.length; i++) {
      var el = document.getElementById('panel-' + panels[i]);
      if (el) el.style.display = panels[i] === name ? 'block' : 'none';
    }
    drawerOverlay.style.display = '-webkit-flex';
    drawerOverlay.style.display = 'flex';
  }

  function closeDrawer() {
    state.activeDrawer = null;
    drawerOverlay.style.display = 'none';
  }

  // Dock drawer buttons
  var dockBtns = document.getElementById('dockBar').getElementsByTagName('button');
  for (var db = 0; db < dockBtns.length; db++) {
    (function (btn) {
      var drawer = btn.getAttribute('data-drawer');
      if (drawer) {
        btn.addEventListener('click', function () {
          openDrawer(drawer);
        });
      }
    })(dockBtns[db]);
  }

  btnCloseDrawer.addEventListener('click', closeDrawer);
  drawerOverlay.addEventListener('click', function (e) {
    if (e.target === drawerOverlay) closeDrawer();
  });

  // Tap canvas to toggle HUD, double-tap to toggle 2x Zoom
  var lastTapAt = 0;
  var draggingPan = false;
  var dragStartX = 0;
  var dragStartY = 0;

  displayCanvas.addEventListener('click', function () {
    var now = Date.now();
    if (now - lastTapAt < 280) {
      toggleZoom2x();
      lastTapAt = 0;
      return;
    }
    lastTapAt = now;
    state.hudHidden = !state.hudHidden;
    appEl.className = state.hudHidden ? 'app-root hud-hidden' : 'app-root';
  });

  function startPan(clientX, clientY) {
    if (!state.zoom2x) return;
    draggingPan = true;
    dragStartX = clientX - state.panX;
    dragStartY = clientY - state.panY;
  }

  function movePan(clientX, clientY) {
    if (!draggingPan || !state.zoom2x) return;
    var maxX = (displayCanvas.width || 640) * 0.35;
    var maxY = (displayCanvas.height || 480) * 0.35;
    state.panX = Math.max(-maxX, Math.min(maxX, clientX - dragStartX));
    state.panY = Math.max(-maxY, Math.min(maxY, clientY - dragStartY));
  }

  function endPan() {
    draggingPan = false;
  }

  displayCanvas.addEventListener('touchstart', function (e) {
    if (e.touches && e.touches.length === 1) {
      startPan(e.touches[0].clientX, e.touches[0].clientY);
    }
  });
  displayCanvas.addEventListener('touchmove', function (e) {
    if (draggingPan && e.touches && e.touches.length === 1) {
      e.preventDefault();
      movePan(e.touches[0].clientX, e.touches[0].clientY);
    }
  });
  displayCanvas.addEventListener('touchend', endPan);

  function toggleZoom2x() {
    state.zoom2x = !state.zoom2x;
    if (!state.zoom2x) {
      state.panX = 0;
      state.panY = 0;
    }
    btnZoom.className = state.zoom2x ? 'dock-btn is-active' : 'dock-btn';
    zoomBadge.style.display = state.zoom2x ? 'inline-block' : 'none';
  }

  btnZoom.addEventListener('click', toggleZoom2x);

  btnSnap.addEventListener('click', function () {
    state.frozen = !state.frozen;
    if (state.frozen) {
      freezeCanvas.width = procCanvas.width;
      freezeCanvas.height = procCanvas.height;
      freezeCtx.drawImage(procCanvas, 0, 0);
    }
    btnSnap.className = state.frozen ? 'dock-btn is-active' : 'dock-btn';
    freezeBadge.style.display = state.frozen ? 'inline-block' : 'none';
  });

  btnRec.addEventListener('click', function () {
    xhrJson('POST', '/api/camera/record', {}, function (code, data) {
      if (code === 200 && data) {
        state.recording = !!data.recording;
      } else {
        state.recording = !state.recording;
      }
      if (state.recording) {
        state.recStartAt = Date.now();
        btnRec.className = 'dock-btn dock-rec is-rec';
        recBtnTxt.textContent = 'STOP';
        recIndicator.className = 'rec-indicator is-rec';
      } else {
        btnRec.className = 'dock-btn dock-rec';
        recBtnTxt.textContent = 'REC';
        recIndicator.className = 'rec-indicator';
      }
    });
  });

  // Preset buttons
  document.getElementById('presetGrid').addEventListener('click', function (e) {
    var btn = e.target;
    var presetName = btn.getAttribute('data-preset');
    if (!presetName || !PRESETS[presetName]) return;
    state.preset = presetName;
    var p = PRESETS[presetName];
    state.exp = p.exp;
    state.con = p.con;
    state.sat = p.sat;
    state.temp = p.temp;
    state.tint = p.tint;
    syncColorSliders();
    setActiveChip('presetGrid', 'data-preset', presetName);
    rebuild1DLut();
  });

  function syncColorSliders() {
    document.getElementById('rngLutMix').value = state.lutMix;
    document.getElementById('valLutMix').textContent = state.lutMix + '%';
    document.getElementById('rngExp').value = state.exp;
    document.getElementById('valExp').textContent = (state.exp > 0 ? '+' : '') + state.exp;
    document.getElementById('rngContrast').value = state.con;
    document.getElementById('valContrast').textContent = (state.con > 0 ? '+' : '') + state.con;
    document.getElementById('rngSat').value = state.sat;
    document.getElementById('valSat').textContent = state.sat + '%';
    document.getElementById('rngTemp').value = state.temp;
    document.getElementById('valTemp').textContent = (state.temp > 0 ? '+' : '') + state.temp;
    document.getElementById('rngTint').value = state.tint;
    document.getElementById('valTint').textContent = (state.tint > 0 ? '+' : '') + state.tint;
  }

  function bindRange(id, onChange) {
    var el = document.getElementById(id);
    el.addEventListener('input', function () {
      onChange(parseInt(el.value, 10));
    });
    el.addEventListener('change', function () {
      onChange(parseInt(el.value, 10));
    });
  }

  bindRange('rngLutMix', function (v) { state.lutMix = v; syncColorSliders(); rebuild1DLut(); });
  bindRange('rngExp', function (v) { state.exp = v; syncColorSliders(); rebuild1DLut(); });
  bindRange('rngContrast', function (v) { state.con = v; syncColorSliders(); rebuild1DLut(); });
  bindRange('rngSat', function (v) { state.sat = v; syncColorSliders(); rebuild1DLut(); });
  bindRange('rngTemp', function (v) { state.temp = v; syncColorSliders(); rebuild1DLut(); });
  bindRange('rngTint', function (v) { state.tint = v; syncColorSliders(); rebuild1DLut(); });

  document.getElementById('btnResetColor').addEventListener('click', function () {
    state.preset = 'natural';
    state.lutMix = 100;
    state.exp = 0;
    state.con = 6;
    state.sat = 108;
    state.temp = 0;
    state.tint = 0;
    setActiveChip('presetGrid', 'data-preset', 'natural');
    syncColorSliders();
    rebuild1DLut();
  });

  document.getElementById('cubeFileInput').addEventListener('change', function (e) {
    var file = e.target.files && e.target.files[0];
    if (!file) return;
    var reader = new FileReader();
    reader.onload = function (ev) {
      parseCubeFile(ev.target.result || '', file.name);
    };
    reader.readAsText(file);
  });

  document.getElementById('btnClearCube').addEventListener('click', function () {
    state.cubeLut = null;
    state.cubeName = '';
    document.getElementById('cubeFileName').textContent = 'Belum ada file .cube';
    document.getElementById('btnClearCube').style.display = 'none';
    rebuild1DLut();
  });

  // Tools events
  document.getElementById('peakingGrid').addEventListener('click', function (e) {
    var val = e.target.getAttribute('data-peaking');
    if (!val) return;
    state.peaking = val;
    setActiveChip('peakingGrid', 'data-peaking', val);
  });

  bindRange('rngPeakThresh', function (v) {
    state.peakThresh = v;
    document.getElementById('valPeakThresh').textContent = String(v);
  });

  document.getElementById('zebraGrid').addEventListener('click', function (e) {
    var val = e.target.getAttribute('data-zebra');
    if (val === null) return;
    state.zebra = parseInt(val, 10);
    setActiveChip('zebraGrid', 'data-zebra', val);
  });

  var btnFalseColor = document.getElementById('btnFalseColor');
  btnFalseColor.addEventListener('click', function () {
    state.falseColor = !state.falseColor;
    btnFalseColor.textContent = 'False Color: ' + (state.falseColor ? 'ON' : 'OFF');
    btnFalseColor.className = state.falseColor ? 'chip-btn chip-active' : 'chip-btn';
    ireLegend.style.display = state.falseColor ? 'block' : 'none';
  });

  var btnHistogram = document.getElementById('btnHistogram');
  btnHistogram.addEventListener('click', function () {
    state.showHist = !state.showHist;
    btnHistogram.textContent = 'Histogram: ' + (state.showHist ? 'ON' : 'OFF');
    btnHistogram.className = state.showHist ? 'chip-btn chip-active' : 'chip-btn';
    histBox.style.display = state.showHist ? 'block' : 'none';
  });

  document.getElementById('perfGrid').addEventListener('click', function (e) {
    var val = e.target.getAttribute('data-perf');
    if (!val) return;
    state.procWidth = parseInt(val, 10);
    setActiveChip('perfGrid', 'data-perf', val);
  });

  // Guides events
  document.getElementById('aspectGrid').addEventListener('click', function (e) {
    var val = e.target.getAttribute('data-aspect');
    if (!val) return;
    state.aspect = val;
    setActiveChip('aspectGrid', 'data-aspect', val);
  });

  bindRange('rngMaskAlpha', function (v) {
    state.maskAlpha = v;
    document.getElementById('valMaskAlpha').textContent = v + '%';
  });

  document.getElementById('gridTypeRow').addEventListener('click', function (e) {
    var val = e.target.getAttribute('data-grid');
    if (!val) return;
    state.grid = val;
    setActiveChip('gridTypeRow', 'data-grid', val);
  });

  var btnMirrorH = document.getElementById('btnMirrorH');
  btnMirrorH.addEventListener('click', function () {
    state.mirrorH = !state.mirrorH;
    btnMirrorH.textContent = 'Mirror H (Selfie): ' + (state.mirrorH ? 'ON' : 'OFF');
    btnMirrorH.className = state.mirrorH ? 'chip-btn chip-active' : 'chip-btn';
  });

  var btnFlipV = document.getElementById('btnFlipV');
  btnFlipV.addEventListener('click', function () {
    state.flipV = !state.flipV;
    btnFlipV.textContent = 'Flip V: ' + (state.flipV ? 'ON' : 'OFF');
    btnFlipV.className = state.flipV ? 'chip-btn chip-active' : 'chip-btn';
  });

  // Source events
  document.getElementById('sourceModeGrid').addEventListener('click', function (e) {
    var mode = e.target.getAttribute('data-mode');
    if (!mode) return;
    state.mode = mode;
    syncSourceUi();
    xhrJson('POST', '/api/mode', { mode: mode }, function () {
      attachStream();
      pollServerStatus();
    });
  });

  document.getElementById('simFeedGrid').addEventListener('click', function (e) {
    var feed = e.target.getAttribute('data-simfeed');
    if (!feed) return;
    state.simFeed = feed;
    setActiveChip('simFeedGrid', 'data-simfeed', feed);
  });

  document.getElementById('btnScanWifi').addEventListener('click', function () {
    var listEl = document.getElementById('discoveredList');
    listEl.innerHTML = '<span class="hint-text">Memindai SSDP Wi-Fi...</span>';
    xhrJson('POST', '/api/camera/discover', {}, function (code, data) {
      if (code !== 200 || !data.cameras || data.cameras.length === 0) {
        listEl.innerHTML = '<span class="hint-text">Kamera belum terdeteksi via SSDP. Pastikan Wi-Fi terhubung ke ZV-E10 atau isi IP manual (192.168.122.1).</span>';
        return;
      }
      var html = '';
      for (var i = 0; i < data.cameras.length; i++) {
        var cam = data.cameras[i];
        html += '<button type="button" class="chip-btn" data-camip="' + cam.ip + '">' + (cam.friendlyName || 'Sony') + ' (' + cam.ip + ')</button>';
      }
      listEl.innerHTML = html;
    });
  });

  document.getElementById('discoveredList').addEventListener('click', function (e) {
    var ip = e.target.getAttribute('data-camip');
    if (!ip) return;
    document.getElementById('inpCameraIp').value = ip;
  });

  document.getElementById('btnConnectWifi').addEventListener('click', function () {
    var ip = document.getElementById('inpCameraIp').value || '192.168.122.1';
    state.mode = 'sony-wifi';
    syncSourceUi();
    xhrJson('POST', '/api/camera/connect', { ip: ip }, function (code, data) {
      if (code !== 200) {
        alert('Gagal konek ke ZV-E10: ' + (data && data.error ? data.error : 'Timeout'));
      }
      attachStream();
      pollServerStatus();
    });
  });

  document.getElementById('btnDisconnectWifi').addEventListener('click', function () {
    xhrJson('POST', '/api/camera/disconnect', {}, function () {
      pollServerStatus();
    });
  });

  // Boot
  rebuild1DLut();
  syncColorSliders();
  syncSourceUi();
  pollServerStatus();
  setInterval(pollServerStatus, 2000);
  window.requestAnimationFrame(renderTick);
})();
