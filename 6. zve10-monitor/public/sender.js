(function () {
  'use strict';

  const selCamera = document.getElementById('selCamera');
  const selRes = document.getElementById('selRes');
  const selFps = document.getElementById('selFps');
  const rngQual = document.getElementById('rngQual');
  const lblQual = document.getElementById('lblQual');

  const btnRefresh = document.getElementById('btnRefresh');
  const btnStartCam = document.getElementById('btnStartCam');
  const btnStartScreen = document.getElementById('btnStartScreen');
  const btnStop = document.getElementById('btnStop');

  const txtStatus = document.getElementById('txtStatus');
  const txtFps = document.getElementById('txtFps');
  const txtKb = document.getElementById('txtKb');
  const ipadUrlBox = document.getElementById('ipadUrlBox');
  const previewVideo = document.getElementById('previewVideo');

  const capCanvas = document.createElement('canvas');
  const capCtx = capCanvas.getContext('2d');

  let mediaStream = null;
  let sendTimer = null;
  let inFlight = false;
  let sentCount = 0;
  let fpsTimer = Date.now();

  rngQual.addEventListener('input', () => {
    lblQual.textContent = rngQual.value + '%';
  });

  async function refreshDevices() {
    try {
      const temp = await navigator.mediaDevices.getUserMedia({ video: true, audio: false });
      temp.getTracks().forEach((t) => t.stop());
    } catch (_) {}

    const devices = await navigator.mediaDevices.enumerateDevices();
    const videos = devices.filter((d) => d.kind === 'videoinput');
    selCamera.innerHTML = '';
    if (videos.length === 0) {
      const opt = document.createElement('option');
      opt.value = '';
      opt.textContent = 'Tidak ada kamera terdeteksi';
      selCamera.appendChild(opt);
      return;
    }

    videos.forEach((dev, idx) => {
      const opt = document.createElement('option');
      opt.value = dev.deviceId;
      opt.textContent = dev.label || ('Kamera ' + (idx + 1));
      if (/sony|zv-e10|cam link|capture|usb video/i.test(opt.textContent)) {
        opt.selected = true;
      }
      selCamera.appendChild(opt);
    });
  }

  async function fetchLanInfo() {
    try {
      const res = await fetch('/api/status');
      const data = await res.json();
      if (data.lanUrls && data.lanUrls.length > 0) {
        ipadUrlBox.textContent = 'Buka di Safari iPad Mini 2: ' + data.lanUrls.join('  atau  ');
      } else {
        ipadUrlBox.textContent = 'Buka di Safari iPad Mini 2: http://<IP-PC>:3000';
      }
    } catch (_) {}
  }

  function stopStream() {
    if (sendTimer) {
      clearInterval(sendTimer);
      sendTimer = null;
    }
    if (mediaStream) {
      mediaStream.getTracks().forEach((t) => t.stop());
      mediaStream = null;
    }
    previewVideo.srcObject = null;
    inFlight = false;
    btnStop.disabled = true;
    btnStartCam.disabled = false;
    btnStartScreen.disabled = false;
    txtStatus.textContent = 'Idle';
    txtFps.textContent = '0';
  }

  function startPushLoop() {
    const [wStr, hStr] = selRes.value.split('x');
    const targetW = parseInt(wStr, 10) || 960;
    const targetH = parseInt(hStr, 10) || 540;
    const fps = parseInt(selFps.value, 10) || 24;

    capCanvas.width = targetW;
    capCanvas.height = targetH;

    fetch('/api/mode', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ mode: 'usb-bridge' })
    }).catch(() => {});

    sentCount = 0;
    fpsTimer = Date.now();

    sendTimer = setInterval(() => {
      if (inFlight || !mediaStream || previewVideo.readyState < 2) return;
      inFlight = true;

      capCtx.drawImage(previewVideo, 0, 0, targetW, targetH);
      const quality = parseInt(rngQual.value, 10) / 100;

      capCanvas.toBlob(async (blob) => {
        try {
          if (blob) {
            const res = await fetch('/api/push-frame', {
              method: 'POST',
              headers: { 'Content-Type': 'image/jpeg' },
              body: blob
            });
            if (res.ok) {
              txtKb.textContent = (blob.size / 1024).toFixed(1) + ' KB';
              sentCount++;
              const now = Date.now();
              if (now - fpsTimer >= 1000) {
                txtFps.textContent = String(sentCount);
                sentCount = 0;
                fpsTimer = now;
              }
            }
          }
        } catch (_) {
        } finally {
          inFlight = false;
        }
      }, 'image/jpeg', quality);
    }, Math.round(1000 / fps));
  }

  btnRefresh.addEventListener('click', refreshDevices);

  btnStartCam.addEventListener('click', async () => {
    stopStream();
    try {
      const deviceId = selCamera.value;
      const constraints = {
        video: deviceId
          ? { deviceId: { exact: deviceId }, width: { ideal: 1280 }, height: { ideal: 720 } }
          : { width: { ideal: 1280 }, height: { ideal: 720 } },
        audio: false
      };
      mediaStream = await navigator.mediaDevices.getUserMedia(constraints);
      previewVideo.srcObject = mediaStream;
      btnStop.disabled = false;
      btnStartCam.disabled = true;
      btnStartScreen.disabled = true;
      txtStatus.textContent = 'Streaming Kamera';
      startPushLoop();
    } catch (err) {
      alert('Gagal membuka kamera: ' + err.message);
    }
  });

  btnStartScreen.addEventListener('click', async () => {
    stopStream();
    try {
      mediaStream = await navigator.mediaDevices.getDisplayMedia({ video: true, audio: false });
      previewVideo.srcObject = mediaStream;
      mediaStream.getVideoTracks()[0].addEventListener('ended', stopStream);
      btnStop.disabled = false;
      btnStartCam.disabled = true;
      btnStartScreen.disabled = true;
      txtStatus.textContent = 'Streaming Layar PC';
      startPushLoop();
    } catch (err) {
      alert('Gagal share layar: ' + err.message);
    }
  });

  btnStop.addEventListener('click', stopStream);

  refreshDevices();
  fetchLanInfo();
})();
