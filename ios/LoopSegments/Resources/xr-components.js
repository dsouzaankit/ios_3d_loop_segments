// Quest XR player engine (A-Frame components): the one editable copy, quest_tools/xr/xr-components.js.
// Used by ios_3d_loop_segments /xr (a generated copy in ios/LoopSegments/Resources, written by
// quest_tools/xr/Sync-QuestXrEngine.ps1; deploy.ps1 refuses a stale one) and by 3d_playlist_local's
// PC XR page (serve_xr_page.py serves this folder directly). Each page keeps its own xr-app.js /
// xr-player.html. Page knobs read here: window.__xrProjection (vr180 default | fisheye | flat),
// window.__xrZoom / __xrDist. Matroska AV1 (V_AV1) and
// MP4 av01 are both detected.
(function () {
  var THREE = window.AFRAME && AFRAME.THREE ? AFRAME.THREE : window.THREE;
  if (!THREE || !window.AFRAME) return;

  // Shared video texture for left/right hemispheres (one decode).
  var __xrVideoTex = null;
  function xrEnsureVideoTexture(video) {
    if (!video || !video.videoWidth) return null;
    if (!__xrVideoTex) {
      __xrVideoTex = new THREE.VideoTexture(video);
      __xrVideoTex.minFilter = THREE.LinearFilter;
      __xrVideoTex.magFilter = THREE.LinearFilter;
      __xrVideoTex.generateMipmaps = false;
      __xrVideoTex.wrapS = THREE.ClampToEdgeWrapping;
      __xrVideoTex.wrapT = THREE.ClampToEdgeWrapping;
      if ("colorSpace" in __xrVideoTex && THREE.SRGBColorSpace) {
        __xrVideoTex.colorSpace = THREE.SRGBColorSpace;
      } else if ("encoding" in __xrVideoTex && THREE.sRGBEncoding) {
        __xrVideoTex.encoding = THREE.sRGBEncoding;
      }
    }
    __xrVideoTex.needsUpdate = true;
    return __xrVideoTex;
  }

  // Shared DOM canvas. A-Frame material src (not a raw CanvasTexture) — Quest 3 AR
  // drops MeshBasicMaterial maps, which blanked both clips after the 1536 downscale.
  window.__xrZoom = 1;
  // Skybox-style: meters to push the dome along world -Z (session forward). 0 = centered.
  window.__xrDist = 0;
  var __xrDs = { canvas: null, ctx: null, codecSrc: "", av1: false, suspendBlit: false, exiting: false, sawAv1Tex: false };
  // Player script (second IIFE) must see these — bare refs otherwise throw and leave
  // "Checking WebXR…" / "Loading playlists…" stuck (PC + Quest).
  window.__xrDs = __xrDs;
  var __xrLogBuf = [];
  var __xrLogFlushTimer = 0;
  function xrDebugSnapshot() {
    var v = document.getElementById("chroma-stream");
    var mode = "";
    try {
      var el = document.getElementById("chroma-sphere");
      var c = el && el.components && el.components["chroma-stereo-sbs"];
      mode = (c && c._mode) || "";
    } catch (eM) {}
    return {
      t: Date.now(),
      presenting: !!xrIsPresenting(),
      exiting: !!__xrDs.exiting,
      suspendBlit: !!__xrDs.suspendBlit,
      av1: !!__xrDs.av1,
      av1Known: !!__xrDs.av1Known,
      sawAv1Tex: !!__xrDs.sawAv1Tex,
      mode: mode,
      resolved: !!__xrDs.resolved,
      codecSrc: (__xrDs.codecSrc || "").slice(-80),
      videoSrc: v ? ((v.currentSrc || v.src || "").slice(-80)) : "",
      paused: !!(v && v.paused),
      vw: v ? (v.videoWidth || 0) : 0,
      vh: v ? (v.videoHeight || 0) : 0,
      ct: v ? (Number(v.currentTime) || 0) : 0,
      note: (typeof window.__xrTexNote === "string") ? window.__xrTexNote : ""
    };
  }
  function xrLog(msg, extra) {
    var line = new Date().toISOString() + " " + String(msg || "");
    if (extra != null) {
      try { line += " " + JSON.stringify(extra); } catch (eJ) {}
    }
    __xrLogBuf.push(line);
    if (__xrLogBuf.length > 80) __xrLogBuf.splice(0, __xrLogBuf.length - 80);
    if (__xrLogFlushTimer) return;
    __xrLogFlushTimer = setTimeout(function () {
      __xrLogFlushTimer = 0;
      var batch = __xrLogBuf.splice(0, __xrLogBuf.length);
      if (!batch.length) return;
      var body = JSON.stringify({ lines: batch, snapshot: xrDebugSnapshot() });
      try {
        fetch("xr_debug.json", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: body,
          keepalive: true
        }).catch(function () {});
      } catch (ePost) {}
    }, 400);
  }
  function xrIsPresenting() {
    try {
      var scene = document.querySelector("a-scene");
      return !!(scene && scene.renderer && scene.renderer.xr && scene.renderer.xr.isPresenting);
    } catch (e) {
      return false;
    }
  }
  function xrClearAv1Flags() {
    __xrDs.av1 = false;
    __xrDs.av1Known = false;
    __xrDs.codecSrc = "";
    __xrDs.codecPending = "";
    __xrDs.codecRetrySrc = "";
    __xrDs.codecRetryAfter = 0;
    __xrDs.resolved = null;
    __xrDs.resolvedSrc = "";
  }
  function xrClearComponentModes() {
    try {
      ["chroma-screen", "chroma-sphere", "chroma-sphere-right"].forEach(function (id) {
        var el = document.getElementById(id);
        var comp = el && el.components && el.components["chroma-stereo-sbs"];
        if (!comp) return;
        comp._mode = "";
        comp._gpuSig = "";
        comp._uvZoom = null;
        comp._uvEyeApplied = null;
        comp._domeGeoReady = false;
      });
    } catch (eComp) {}
  }
  // Disposing a 6K AV1 RT / VideoTexture while WebXR is still presenting freezes Quest.
  function xrDisposeAv1Gpu() {
    try { if (__xrDs.rt) __xrDs.rt.dispose(); } catch (eRt) {}
    __xrDs.rt = null;
    __xrDs.rtW = 0;
    __xrDs.rtH = 0;
    // The texture is gone. Drop the handle so Enter VR does not sample it.
    __xrDs.resolved = null;
    __xrDs.resolvedSrc = "";
    // Do not dispose __xrVideoTex here — Quest then blacks A-Frame's video map too.
    if (__xrVideoTex) {
      try { __xrVideoTex.needsUpdate = false; } catch (eStop) {}
    }
  }
  function xrScheduleDisposeAv1Gpu() {
    var token = (__xrDs.disposeToken || 0) + 1;
    __xrDs.disposeToken = token;
    setTimeout(function () {
      if (__xrDs.disposeToken !== token) return;
      if (xrIsPresenting()) {
        xrScheduleDisposeAv1Gpu();
        return;
      }
      xrDisposeAv1Gpu();
      __xrDs.suspendBlit = false;
    }, 700);
  }
  // Soft stop for AR/VR exit. Keep the last blit and the codec — clearing them
  // made the next Enter VR seed the dome from a canvas (AV1 tile atlas, or empty).
  function xrSuspendAv1Pipeline() {
    __xrDs.suspendBlit = true;
    xrClearComponentModes();
  }
  // Still in XR: re-probe the new clip but keep the last RT on screen (no black hole).
  function xrPrepareNewClip() {
    __xrDs.disposeToken = (__xrDs.disposeToken || 0) + 1;
    __xrDs.suspendBlit = false;
    __xrDs.av1 = false;
    __xrDs.av1Known = false;
    __xrDs.codecSrc = "";
    __xrDs.codecPending = "";
    __xrDs.codecRetrySrc = "";
    __xrDs.codecRetryAfter = 0;
    __xrDs.lastBlitTime = -1;
    __xrDs.needsMaterialKick = true;
    // Keep __xrDs.resolved + RT until the first blit of the new clip replaces them.
    xrClearComponentModes();
    try { xrForgetStaleCanvases(document.getElementById("chroma-stream")); } catch (eBag) {}
  }
  function xrResetPlaybackPipeline() {
    __xrDs.suspendBlit = true;
    __xrDs.exiting = false;
    xrClearAv1Flags();
    xrClearComponentModes();
    try { xrForgetStaleCanvases(document.getElementById("chroma-stream")); } catch (eBag) {}
    __xrDs.lastBlitTime = -1;
    // Keep sawAv1Tex for this page load — once Quest has blitted AV1, native
    // VideoTexture stays unreliable; canvas path must continue after Files.
    if (xrIsPresenting()) {
      xrScheduleDisposeAv1Gpu();
      return;
    }
    xrDisposeAv1Gpu();
    __xrDs.suspendBlit = false;
  }
  window.xrIsPresenting = xrIsPresenting;
  window.xrLog = xrLog;
  window.xrSuspendAv1Pipeline = xrSuspendAv1Pipeline;
  window.xrScheduleDisposeAv1Gpu = xrScheduleDisposeAv1Gpu;
  window.xrPrepareNewClip = xrPrepareNewClip;
  window.xrResetPlaybackPipeline = xrResetPlaybackPipeline;
  // Quest's 2D canvas draw of an AV1 <video> copies the decoder tile atlas
  // (one wide tile on top, two tiles splitting the bottom), not the picture.
  // A GPU pass that samples the whole video texture forces every tile to update.
  function xrWatchAv1(video) {
    var src = (video && (video.currentSrc || video.src)) || "";
    if (!src) return false;
    if (__xrDs.av1Known && __xrDs.codecSrc === src) return __xrDs.av1 === true;
    var nowMs = Date.now();
    if (__xrDs.codecPending === src) return __xrDs.av1 === true;
    if (__xrDs.codecRetrySrc === src && __xrDs.codecRetryAfter && nowMs < __xrDs.codecRetryAfter) {
      return __xrDs.av1 === true;
    }
    __xrDs.codecPending = src;
    __xrDs.codecSrc = src;
    __xrDs.av1Known = false;
    // Do not keep the previous clip's AV1 flag while the new probe runs.
    // Leave __xrDs.resolved up so the dome holds the last picture until this probe finishes.
    __xrDs.av1 = false;
    function hasAv01(buf) {
      // Box type only. A raw "av01" scan false-positives inside HEVC mdat and then
      // the dome stays on the AV1 blit path (blank after a real AV1 clip).
      var u8 = new Uint8Array(buf);
      // Matroska / WebM: CodecID element (0x86), 1-byte size 5 (0x85), "V_AV1". Lives in the
      // Tracks element near the start of the file.
      for (var k = 0; k + 7 <= u8.length; k++) {
        if (u8[k] === 0x86 && u8[k + 1] === 0x85 && u8[k + 2] === 86 && u8[k + 3] === 95 &&
            u8[k + 4] === 65 && u8[k + 5] === 86 && u8[k + 6] === 49) return true;
      }
      for (var i = 0; i + 8 <= u8.length; i++) {
        var size = (u8[i] << 24) | (u8[i + 1] << 16) | (u8[i + 2] << 8) | u8[i + 3];
        if (size < 8 || size > 16777216) continue;
        if (u8[i + 4] === 97 && u8[i + 5] === 118 && u8[i + 6] === 48 && u8[i + 7] === 49) return true;
      }
      return false;
    }
    function finish(isAv1) {
      if (__xrDs.codecSrc !== src && __xrDs.codecPending !== src) return;
      __xrDs.codecSrc = src;
      __xrDs.av1 = !!isAv1;
      __xrDs.av1Known = true;
      __xrDs.codecPending = "";
      // HEVC must not keep sampling the previous AV1 render target.
      // Do not dispose the VideoTexture here — on Quest that poisons the same
      // <video> for A-Frame preview/AR and both stay black until a full reload.
      if (!isAv1) {
        __xrDs.resolved = null;
        __xrDs.lastBlitTime = -1;
        if (__xrVideoTex) {
          try { __xrVideoTex.needsUpdate = false; } catch (eStop) {}
        }
      }
      __xrDs.needsMaterialKick = true;
      try { xrLog("codec", { av1: !!isAv1, sawAv1Tex: !!__xrDs.sawAv1Tex, src: (src || "").slice(-60) }); } catch (eLog) {}
    }
    function fail() {
      if (__xrDs.codecSrc !== src && __xrDs.codecPending !== src) return;
      __xrDs.av1 = false;
      __xrDs.av1Known = false;
      __xrDs.codecPending = "";
      __xrDs.codecSrc = "";
      __xrDs.codecRetrySrc = src;
      __xrDs.codecRetryAfter = Date.now() + 1200;
    }
    fetch(src, { headers: { Range: "bytes=0-524287" } }).then(function (r) {
      if (!r.ok && r.status !== 206) throw new Error("range");
      var total = 0;
      var cr = r.headers.get("Content-Range") || "";
      var m = /\/(\d+)\s*$/.exec(cr);
      if (m) total = parseInt(m[1], 10) || 0;
      return r.arrayBuffer().then(function (buf) { return { buf: buf, total: total }; });
    }).then(function (pack) {
      if (__xrDs.codecSrc !== src && __xrDs.codecPending !== src) return;
      if (hasAv01(pack.buf)) { finish(true); return; }
      var tailReq = null;
      if (pack.total > 524288) {
        var start = pack.total - 524288;
        tailReq = fetch(src, { headers: { Range: "bytes=" + start + "-" + (pack.total - 1) } });
      } else if (!pack.total) {
        tailReq = fetch(src, { headers: { Range: "bytes=-524288" } });
      }
      if (!tailReq) { finish(false); return; }
      return tailReq.then(function (r2) {
        if (!r2.ok && r2.status !== 206) throw new Error("tail");
        return r2.arrayBuffer();
      }).then(function (tail) { finish(hasAv01(tail)); });
    }).catch(function () { fail(); });
    return __xrDs.av1 === true;
  }
  function xrBlitFullVideo(renderer, video) {
    if (!renderer || !video || !video.videoWidth) return null;
    // Never blit while exiting AR/VR or after the session has ended.
    if (__xrDs.suspendBlit) return null;
    var xr = renderer.xr;
    if (!xr || !xr.isPresenting) return null;
    if (__xrDs.blitting) return __xrDs.resolved || null;
    var tex = xrEnsureVideoTexture(video);
    if (!tex) return null;
    // Quest lenses do not need a 4K+ blit every frame — that was crushing AR fps.
    var maxW = 6144;
    var scale = Math.min(maxW / video.videoWidth, maxW / video.videoHeight, 1);
    var w = Math.max(2, Math.floor(video.videoWidth * scale / 2) * 2);
    var h = Math.max(2, Math.floor(video.videoHeight * scale / 2) * 2);
    if (!__xrDs.rt || __xrDs.rtW !== w || __xrDs.rtH !== h) {
      try { if (__xrDs.rt) __xrDs.rt.dispose(); } catch (eRt) {}
      __xrDs.rt = new THREE.WebGLRenderTarget(w, h, {
        minFilter: THREE.LinearFilter,
        magFilter: THREE.LinearFilter,
        depthBuffer: false,
        stencilBuffer: false
      });
      __xrDs.rt.texture.generateMipmaps = false;
      if (THREE.LinearSRGBColorSpace && "colorSpace" in __xrDs.rt.texture) {
        __xrDs.rt.texture.colorSpace = THREE.LinearSRGBColorSpace;
      }
      __xrDs.rtW = w;
      __xrDs.rtH = h;
    }
    if (!__xrDs.blitCam) {
      __xrDs.blitCam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 2);
      __xrDs.blitScene = new THREE.Scene();
      // Copy the video texels unchanged. Do not flip V — that inverted AV1 in AR.
      __xrDs.blitMat = new THREE.RawShaderMaterial({
        uniforms: { tex: { value: tex } },
        vertexShader: [
          "attribute vec3 position;",
          "attribute vec2 uv;",
          "uniform mat4 projectionMatrix;",
          "uniform mat4 modelViewMatrix;",
          "varying vec2 vUv;",
          "void main(){",
          "  vUv = uv;",
          "  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);",
          "}"
        ].join("\n"),
        fragmentShader: [
          "precision highp float;",
          "uniform sampler2D tex;",
          "varying vec2 vUv;",
          "void main(){ gl_FragColor = texture2D(tex, vUv); }"
        ].join("\n"),
        depthTest: false,
        depthWrite: false
      });
      __xrDs.blitScene.add(new THREE.Mesh(new THREE.PlaneGeometry(2, 2), __xrDs.blitMat));
    }
    __xrDs.blitMat.uniforms.tex.value = tex;
    tex.needsUpdate = true;
    var wasEnabled = !!xr.enabled;
    var prev = renderer.getRenderTarget();
    var prevClear = renderer.autoClear;
    if (!__xrDs.viewport) __xrDs.viewport = new THREE.Vector4();
    if (!__xrDs.scissor) __xrDs.scissor = new THREE.Vector4();
    var prevScissorTest = false;
    try { renderer.getViewport(__xrDs.viewport); } catch (eVp) {}
    try { renderer.getScissor(__xrDs.scissor); } catch (eSc) {}
    try { prevScissorTest = !!renderer.getScissorTest(); } catch (eSt) {}
    function restoreBlit() {
      try { renderer.setRenderTarget(prev); } catch (eSet) {}
      try {
        renderer.setViewport(__xrDs.viewport.x, __xrDs.viewport.y, __xrDs.viewport.z, __xrDs.viewport.w);
      } catch (eVp2) {}
      try {
        renderer.setScissor(__xrDs.scissor.x, __xrDs.scissor.y, __xrDs.scissor.z, __xrDs.scissor.w);
      } catch (eSc2) {}
      try { renderer.setScissorTest(prevScissorTest); } catch (eSt2) {}
      renderer.autoClear = prevClear;
      // Only restore XR if the session is still live — enabling during teardown hangs Quest.
      try {
        if (xr.isPresenting) xr.enabled = wasEnabled;
      } catch (eXr) {}
      __xrDs.blitting = false;
    }
    __xrDs.blitting = true;
    try {
      xr.enabled = false;
      renderer.autoClear = true;
      renderer.setRenderTarget(__xrDs.rt);
      renderer.render(__xrDs.blitScene, __xrDs.blitCam);
    } catch (eBlit) {
      restoreBlit();
      return null;
    }
    restoreBlit();
    __xrDs.sawAv1Tex = true;
    return __xrDs.rt ? __xrDs.rt.texture : null;
  }
  // Quest flat preview. drawImage of AV1 is the tile atlas, and xr-chroma on a
  // video texture stays black. Blit a small keyed frame and hand A-Frame a canvas.
  function xrKeyedPreviewCanvas(renderer, video, chroma) {
    if (!renderer || !video || !video.videoWidth || !chroma) return null;
    if (__xrDs.exiting || __xrDs.suspendBlit || __xrDs.blitting) return null;
    var tex = xrEnsureVideoTexture(video);
    if (!tex) return null;
    var limit = 1280;
    var scale = Math.min(limit / video.videoWidth, limit / video.videoHeight, 1);
    var w = Math.max(2, Math.floor(video.videoWidth * scale / 2) * 2);
    var h = Math.max(2, Math.floor(video.videoHeight * scale / 2) * 2);
    var srcNow = xrVideoSrc(video);
    var bag = xrSlotBag("flat");
    var stamp = (video.currentTime || 0).toFixed(3) + "|" + w + "x" + h + "|gpuc" + (chroma.keyColor || "") + "|" + srcNow;
    if (bag.stamp === stamp && bag.canvas && bag.canvas.width === w && bag.src === srcNow) return bag.canvas;
    var nowMs = Date.now();
    if (bag.canvas && bag.src === srcNow && __xrDs.previewReadAt && (nowMs - __xrDs.previewReadAt) < 120) {
      return bag.canvas;
    }
    var key = new THREE.Color(chroma.keyColor || "#00ff00");
    var sim = (chroma.similarity == null) ? 0.3 : chroma.similarity;
    var smo = (chroma.smoothness == null) ? 0.08 : chroma.smoothness;
    if (!__xrDs.previewRt || __xrDs.previewW !== w || __xrDs.previewH !== h) {
      try { if (__xrDs.previewRt) __xrDs.previewRt.dispose(); } catch (eRt) {}
      __xrDs.previewRt = new THREE.WebGLRenderTarget(w, h, {
        minFilter: THREE.LinearFilter,
        magFilter: THREE.LinearFilter,
        type: THREE.UnsignedByteType,
        format: THREE.RGBAFormat,
        depthBuffer: false,
        stencilBuffer: false
      });
      __xrDs.previewRt.texture.generateMipmaps = false;
      __xrDs.previewW = w;
      __xrDs.previewH = h;
      __xrDs.previewBuf = null;
    }
    if (!__xrDs.previewMat) {
      __xrDs.previewCam = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 2);
      __xrDs.previewScene = new THREE.Scene();
      __xrDs.previewMat = new THREE.RawShaderMaterial({
        uniforms: {
          tex: { value: tex },
          keyColor: { value: key },
          similarity: { value: sim },
          smoothness: { value: smo }
        },
        vertexShader: [
          "attribute vec3 position;",
          "attribute vec2 uv;",
          "uniform mat4 projectionMatrix;",
          "uniform mat4 modelViewMatrix;",
          "varying vec2 vUv;",
          "void main(){",
          "  vUv = vec2(uv.x, 1.0 - uv.y);",
          "  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);",
          "}"
        ].join("\n"),
        fragmentShader: [
          "precision highp float;",
          "uniform sampler2D tex;",
          "uniform vec3 keyColor;",
          "uniform float similarity;",
          "uniform float smoothness;",
          "varying vec2 vUv;",
          "void main(){",
          "  vec4 videoColor = texture2D(tex, vUv);",
          "  float cr = 0.5 * videoColor.r - 0.4187 * videoColor.g - 0.0813 * videoColor.b;",
          "  float cb = -0.1687 * videoColor.r - 0.3313 * videoColor.g + 0.5 * videoColor.b;",
          "  float keyCr = 0.5 * keyColor.r - 0.4187 * keyColor.g - 0.0813 * keyColor.b;",
          "  float keyCb = -0.1687 * keyColor.r - 0.3313 * keyColor.g + 0.5 * keyColor.b;",
          "  float dist = sqrt((cr - keyCr) * (cr - keyCr) + (cb - keyCb) * (cb - keyCb));",
          "  float blend = smoothstep(similarity, similarity + smoothness, dist);",
          // Key colour pure black = luma key (a chroma key cannot separate black from greys/whites).
          // Luma is taken back to ~sRGB so the thresholds match the canvas path (15..28 / 255).
          "  if (max(keyColor.r, max(keyColor.g, keyColor.b)) < 0.004) blend = smoothstep(0.06, 0.11, pow(max(dot(videoColor.rgb, vec3(0.299, 0.587, 0.114)), 0.0), 1.0 / 2.2));",
          "  gl_FragColor = vec4(videoColor.rgb * blend, blend);",
          "}"
        ].join("\n"),
        depthTest: false,
        depthWrite: false
      });
      __xrDs.previewScene.add(new THREE.Mesh(new THREE.PlaneGeometry(2, 2), __xrDs.previewMat));
    } else {
      __xrDs.previewMat.uniforms.tex.value = tex;
      __xrDs.previewMat.uniforms.keyColor.value.copy(key);
      __xrDs.previewMat.uniforms.similarity.value = sim;
      __xrDs.previewMat.uniforms.smoothness.value = smo;
    }
    tex.needsUpdate = true;
    var prevTarget = renderer.getRenderTarget();
    var prevClear = renderer.autoClear;
    var xr = renderer.xr;
    var wasEnabled = !!(xr && xr.enabled);
    if (!__xrDs.viewport) __xrDs.viewport = new THREE.Vector4();
    if (!__xrDs.scissor) __xrDs.scissor = new THREE.Vector4();
    var prevScissorTest = false;
    try { renderer.getViewport(__xrDs.viewport); } catch (eVp) {}
    try { renderer.getScissor(__xrDs.scissor); } catch (eSc) {}
    try { prevScissorTest = !!renderer.getScissorTest(); } catch (eSt) {}
    function restorePreview() {
      try { renderer.setRenderTarget(prevTarget); } catch (eSet) {}
      try {
        renderer.setViewport(__xrDs.viewport.x, __xrDs.viewport.y, __xrDs.viewport.z, __xrDs.viewport.w);
      } catch (eVp2) {}
      try {
        renderer.setScissor(__xrDs.scissor.x, __xrDs.scissor.y, __xrDs.scissor.z, __xrDs.scissor.w);
      } catch (eSc2) {}
      try { renderer.setScissorTest(prevScissorTest); } catch (eSt2) {}
      renderer.autoClear = prevClear;
      try { if (xr && xr.isPresenting) xr.enabled = wasEnabled; } catch (eXr) {}
      __xrDs.blitting = false;
    }
    __xrDs.blitting = true;
    try {
      if (xr && xr.isPresenting) xr.enabled = false;
      renderer.autoClear = true;
      renderer.setRenderTarget(__xrDs.previewRt);
      renderer.render(__xrDs.previewScene, __xrDs.previewCam);
      if (!__xrDs.previewBuf || __xrDs.previewBuf.length !== w * h * 4) {
        __xrDs.previewBuf = new Uint8Array(w * h * 4);
      }
      renderer.readRenderTargetPixels(__xrDs.previewRt, 0, 0, w, h, __xrDs.previewBuf);
    } catch (ePreview) {
      restorePreview();
      return null;
    }
    restorePreview();
    var canvas = bag.canvas || document.getElementById("xr-ds-canvas");
    if (!canvas) {
      canvas = document.createElement("canvas");
      canvas.id = "xr-ds-canvas";
      canvas.width = 16;
      canvas.height = 16;
      document.body.appendChild(canvas);
    }
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      bag.ctx = null;
    }
    if (!bag.ctx) bag.ctx = canvas.getContext("2d", { alpha: true });
    var img = bag.ctx.createImageData(w, h);
    img.data.set(__xrDs.previewBuf);
    bag.ctx.putImageData(img, 0, 0);
    bag.canvas = canvas;
    bag.src = srcNow;
    bag.stamp = stamp;
    bag.pendingUpload = true;
    __xrDs.previewReadAt = Date.now();
    __xrDs.sawAv1Tex = true;
    return canvas;
  }
  function xrApplyChromaKey(ctx, cw, ch, keyHex, similarity, smoothness) {
    var img = ctx.getImageData(0, 0, cw, ch);
    var d = img.data;
    var key = new THREE.Color(keyHex || "#00ff00");
    var keyCr = 0.5 * key.r - 0.4187 * key.g - 0.0813 * key.b;
    var keyCb = -0.1687 * key.r - 0.3313 * key.g + 0.5 * key.b;
    var sim = (similarity == null) ? 0.3 : similarity;
    var smo = (smoothness == null) ? 0.08 : smoothness;
    if (smo < 0.0001) smo = 0.0001;
    var edge = sim + smo;
    // Key colour pure black = luma key: near-black pixels go transparent (fisheye background black).
    var lumaKey = Math.max(key.r, key.g, key.b) < 0.004;
    var LUMA_LO = 0.06, LUMA_HI = 0.11;
    for (var i = 0; i < d.length; i += 4) {
      var r = d[i] / 255;
      var g = d[i + 1] / 255;
      var b = d[i + 2] / 255;
      var cr = 0.5 * r - 0.4187 * g - 0.0813 * b;
      var cb = -0.1687 * r - 0.3313 * g + 0.5 * b;
      var dist = Math.sqrt((cr - keyCr) * (cr - keyCr) + (cb - keyCb) * (cb - keyCb));
      var blend;
      if (lumaKey) {
        var y = 0.299 * r + 0.587 * g + 0.114 * b;
        blend = y <= LUMA_LO ? 0 : (y >= LUMA_HI ? 1 : (y - LUMA_LO) / (LUMA_HI - LUMA_LO));
      } else {
        blend = dist <= sim ? 0 : (dist >= edge ? 1 : (dist - sim) / smo);
      }
      d[i + 3] = (blend * 255) | 0;
    }
    ctx.putImageData(img, 0, 0);
  }
  function xrSlotBag(slot) {
    var key = slot === "ar" ? "ar" : "flat";
    if (!__xrDs.bags) __xrDs.bags = {};
    if (!__xrDs.bags[key]) {
      __xrDs.bags[key] = { canvas: null, ctx: null, stamp: "", src: "", readFreq: false, pendingUpload: false };
    }
    return __xrDs.bags[key];
  }
  function xrVideoSrc(video) {
    return (video && (video.currentSrc || video.src)) || "";
  }
  function xrClearBagPixels(bag) {
    if (!bag) return;
    bag.stamp = "";
    bag.src = "";
    bag.pendingUpload = false;
    try {
      if (bag.ctx && bag.canvas) bag.ctx.clearRect(0, 0, bag.canvas.width, bag.canvas.height);
    } catch (e) {}
  }
  // Clip changes must not leave the previous picture in the dome canvas.
  function xrForgetStaleCanvases(video) {
    var src = xrVideoSrc(video);
    if (!__xrDs.bags) return;
    ["flat", "ar"].forEach(function (key) {
      var bag = __xrDs.bags[key];
      if (!bag || !bag.src || bag.src === src) return;
      xrClearBagPixels(bag);
    });
  }
  // Enter VR often cannot draw the <video> yet. Copy the live preview canvas
  // so the dome does not keep the previous attempt's frame.
  function xrSeedArFromFlat(video) {
    var src = xrVideoSrc(video);
    var flat = xrSlotBag("flat");
    if (!flat.canvas || !flat.canvas.width || !flat.src || flat.src !== src) return null;
    var ar = xrSlotBag("ar");
    var canvas = ar.canvas || document.getElementById("xr-ds-ar");
    if (!canvas) {
      canvas = document.createElement("canvas");
      canvas.id = "xr-ds-ar";
      canvas.width = 16;
      canvas.height = 16;
      document.body.appendChild(canvas);
    }
    if (canvas.width !== flat.canvas.width || canvas.height !== flat.canvas.height) {
      canvas.width = flat.canvas.width;
      canvas.height = flat.canvas.height;
      ar.ctx = null;
    }
    if (!ar.ctx) ar.ctx = canvas.getContext("2d", { alpha: true, willReadFrequently: !!ar.readFreq });
    try { ar.ctx.drawImage(flat.canvas, 0, 0); } catch (e) { return null; }
    ar.canvas = canvas;
    ar.src = src;
    ar.stamp = "";
    ar.pendingUpload = true;
    return canvas;
  }
  function xrDrawDownscale(video, limit, chroma, slot) {
    if (!video || !video.videoWidth) return null;
    // CPU chroma reads every pixel. The headset keys on the GPU; this cap is the
    // flat preview and the blit-failure fallback. Preview stays smaller so the page does not hitch.
    if (chroma && slot !== "ar" && limit > 1280) limit = 1280;
    if (chroma && limit > 2048) limit = 2048;
    var bag = xrSlotBag(slot);
    var canvasId = slot === "ar" ? "xr-ds-ar" : "xr-ds-canvas";
    var canvas = bag.canvas || document.getElementById(canvasId);
    if (!canvas) {
      canvas = document.createElement("canvas");
      canvas.id = canvasId;
      canvas.width = 16;
      canvas.height = 16;
      document.body.appendChild(canvas);
    }
    var wantRead = !!chroma;
    if (!bag.ctx || (wantRead && !bag.readFreq)) {
      if (bag.ctx && wantRead && !bag.readFreq) {
        var fresh = document.createElement("canvas");
        fresh.id = canvasId;
        if (canvas.parentNode) canvas.parentNode.replaceChild(fresh, canvas);
        else document.body.appendChild(fresh);
        canvas = fresh;
        bag.ctx = null;
      }
      bag.ctx = canvas.getContext("2d", { alpha: true, willReadFrequently: wantRead });
      bag.readFreq = wantRead;
    }
    bag.canvas = canvas;
    var srcNow = xrVideoSrc(video);
    if (bag.src && bag.src !== srcNow) xrClearBagPixels(bag);
    bag.canvas = canvas;
    var scale = Math.min(limit / video.videoWidth, limit / video.videoHeight, 1);
    var cw = Math.max(2, Math.floor(video.videoWidth * scale / 2) * 2);
    var ch = Math.max(2, Math.floor(video.videoHeight * scale / 2) * 2);
    var stamp = (video.currentTime || 0).toFixed(3) + "|" + cw + "x" + ch + "|" + (chroma ? ("c" + (chroma.keyColor || "")) : "o") + "|" + srcNow;
    if (bag.stamp === stamp && canvas.width === cw && bag.src === srcNow) return canvas;
    if (canvas.width !== cw || canvas.height !== ch) {
      canvas.width = cw;
      canvas.height = ch;
    }
    try {
      bag.ctx.drawImage(video, 0, 0, cw, ch);
    } catch (e1) {
      return null;
    }
    if (chroma) {
      xrApplyChromaKey(bag.ctx, cw, ch, chroma.keyColor, chroma.similarity, chroma.smoothness);
    }
    bag.stamp = stamp;
    bag.src = srcNow;
    bag.pendingUpload = true;
    return canvas;
  }


  /**
   * GPU chroma key. A-Frame owns the video texture (a hand-made VideoTexture shader stays black on Quest).
   * No canvas readback — that read was stalling AR playback and Enter VR.
   */
  AFRAME.registerShader("xr-chroma", {
    schema: {
      src: { type: "map", is: "uniform" },
      keyColor: { type: "color", is: "uniform", default: "#00ff00" },
      similarity: { type: "number", is: "uniform", default: 0.3 },
      smoothness: { type: "number", is: "uniform", default: 0.08 }
    },
    vertexShader: [
      "varying vec2 vUv;",
      "void main() {",
      "  vUv = uv;",
      "  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);",
      "}"
    ].join("\n"),
    fragmentShader: [
      "uniform sampler2D src;",
      "uniform vec3 keyColor;",
      "uniform float similarity;",
      "uniform float smoothness;",
      "varying vec2 vUv;",
      "void main() {",
      "  vec4 videoColor = texture2D(src, vUv);",
      "  float cr = 0.5 * videoColor.r - 0.4187 * videoColor.g - 0.0813 * videoColor.b;",
      "  float cb = -0.1687 * videoColor.r - 0.3313 * videoColor.g + 0.5 * videoColor.b;",
      "  float keyCr = 0.5 * keyColor.r - 0.4187 * keyColor.g - 0.0813 * keyColor.b;",
      "  float keyCb = -0.1687 * keyColor.r - 0.3313 * keyColor.g + 0.5 * keyColor.b;",
      "  float dist = sqrt((cr - keyCr) * (cr - keyCr) + (cb - keyCb) * (cb - keyCb));",
      "  float blend = smoothstep(similarity, similarity + smoothness, dist);",
      // Key colour pure black = luma key (a chroma key cannot separate black from greys/whites).
      // Luma is taken back to ~sRGB so the thresholds match the canvas path (15..28 / 255).
      "  if (max(keyColor.r, max(keyColor.g, keyColor.b)) < 0.004) blend = smoothstep(0.06, 0.11, pow(max(dot(videoColor.rgb, vec3(0.299, 0.587, 0.114)), 0.0), 1.0 / 2.2));",
      "  gl_FragColor = vec4(videoColor.rgb, blend);",
      "}"
    ].join("\n")
  });
  (function () {
    var shader = AFRAME.shaders && AFRAME.shaders["xr-chroma"];
    if (!shader || !shader.prototype || !shader.prototype.init) return;
    var baseInit = shader.prototype.init;
    shader.prototype.init = function (data) {
      baseInit.call(this, data);
      if (!this.material) return;
      this.material.transparent = true;
      this.material.depthWrite = false;
      this.material.toneMapped = false;
      this.material.side = THREE.DoubleSide;
      this.material.alphaTest = 0.08;
    };
  })();

  /**
   * eye: "left" | "right" | "both"
   * SBS VR (Quest and PC): left dome on layer 1, right dome on layer 2. three.js WebXR
   * renders layer 1 only in the left eye and layer 2 only in the right eye, so no
   * per-draw eye detection is needed. AR and mono stay on layer 0 (left dome only).
   */
  AFRAME.registerComponent("chroma-stereo-sbs", {
    schema: {
      keyColor: { type: "color", default: "#00ff00" },
      similarity: { type: "number", default: 0.3 },
      smoothness: { type: "number", default: 0.08 },
      chroma: { type: "boolean", default: false },
      sbs: { type: "boolean", default: true },
      eye: { type: "string", default: "both" },
      // desktop = flat a-video for PC/magic-window; dome = immersive 180° hemisphere
      role: { type: "string", default: "dome" }
    },
    init: function () {
      this.video = document.querySelector("#chroma-stream");
      this._dsCanvas = null;
      this._dsTex = null;
      this._retries = 0;
      this._onApply = this.applyMaterial.bind(this);
      this._onEnterVr = function () {
        var self = this;
        self._yawLocked = false;
        self._poseFrames = 0;
        __xrDs.disposeToken = (__xrDs.disposeToken || 0) + 1;
        __xrDs.exiting = false;
        __xrDs.suspendBlit = false;
        // Drop the blit only when it belongs to another clip. Clearing it on every
        // Enter VR left the dome with no frame until the next blit landed.
        var srcNow = xrVideoSrc(self.video);
        if (__xrDs.resolvedSrc && __xrDs.resolvedSrc !== srcNow) {
          __xrDs.resolved = null;
          __xrDs.resolvedSrc = "";
          __xrDs.lastBlitTime = -1;
        }
        var keepRt = !!(__xrDs.resolved && __xrDs.resolvedSrc === srcNow);
        var seeded = null;
        try { xrForgetStaleCanvases(self.video); } catch (eBag) {}
        // A canvas copy of AV1 is the decoder tile atlas. Keep the blit instead.
        if (!keepRt) {
          try { seeded = xrSeedArFromFlat(self.video); } catch (eSeed) {}
        }
        if (seeded && !self.isDesktopRole()) {
          self._dsCanvas = seeded;
          self._dsSrc = srcNow;
        }
        if (__xrDs.resumeAfterExit && self.video) {
          __xrDs.resumeAfterExit = false;
          try {
            var rp = self.video.play();
            if (rp && rp.catch) rp.catch(function () {});
          } catch (ePlay) {}
        }
        if (__xrVideoTex && (keepRt || (__xrDs.av1Known && __xrDs.av1 === true) || !!self.data.chroma)) {
          try { __xrVideoTex.needsUpdate = true; } catch (eTex) {}
        }
        self._mode = "";
        self._gpuSig = "";
        self._uvZoom = null;
        self._uvEyeApplied = null;
        try { xrLog("enter-vr", { eye: self.data.eye, role: self.data.role, ar: self.isArMode(), seeded: !!seeded, rt: keepRt }); } catch (eL) {}
        function kick() {
          try { self.applySbsUVs(); } catch (eUv) {}
          self.applyMaterial();
          self.syncEyeLayers();
        }
        // Quest AR session startup often resets layers/materials — re-bind a few times.
        kick();
        setTimeout(kick, 50);
        setTimeout(kick, 250);
        setTimeout(kick, 800);
        if (self.data.eye === "left") {
          __xrDs._sessionTicks = 0;
          __xrDs._xrFixes = 0;
        }
      }.bind(this);
      this._onExitVr = function () {
        // Stop AV1/canvas GPU work first. Never applyMaterial / dispose RT while
        // WebXR is still tearing down — that kills Quest Browser after AV1→HEVC.
        __xrDs.exiting = true;
        __xrDs.suspendBlit = true;
        try { xrLog("exit-vr begin", { eye: this.data.eye, sawAv1: !!__xrDs.sawAv1Tex }); } catch (eL0) {}
        xrSuspendAv1Pipeline();
        __xrDs.exiting = true;
        __xrDs.suspendBlit = true;
        this._yawLocked = false;
        this._poseFrames = 0;
        this._mode = "";
        this._gpuSig = "";
        // Pause only through teardown. The blit stays alive for the next Enter VR.
        if (__xrDs.sawAv1Tex && this.video && !this.video.paused) {
          __xrDs.resumeAfterExit = true;
          try { this.video.pause(); } catch (eP) {}
        }
        try { this.syncEyeLayers(); } catch (eLay) {}
        var self = this;
        setTimeout(function () {
          if (xrIsPresenting()) return;
          __xrDs.exiting = false;
          __xrDs.suspendBlit = false;
          try { xrLog("exit-vr settled"); } catch (eL1) {}
          if (__xrDs.resumeAfterExit && self.video) {
            __xrDs.resumeAfterExit = false;
            try {
              var rp = self.video.play();
              if (rp && rp.catch) rp.catch(function () {});
            } catch (eR) {}
          }
          try { self.applyMaterial(); } catch (eMat) {}
        }, 900);
      }.bind(this);
      this.el.addEventListener("object3dset", this._onApply);
      this.el.addEventListener("materialtextureloaded", this._onApply);
      if (this.el.sceneEl) {
        this.el.sceneEl.addEventListener("loaded", this._onApply);
        this.el.sceneEl.addEventListener("enter-vr", this._onEnterVr);
        this.el.sceneEl.addEventListener("exit-vr", this._onExitVr);
      }
      if (this.video) {
        this.video.addEventListener("loadeddata", this._onApply);
        this.video.addEventListener("loadedmetadata", this._onApply);
        this.video.addEventListener("play", this._onApply);
      }
      this.ensureDomeGeometry();
      this.applyMaterial();
    },
    update: function () {
      this.ensureDomeGeometry();
      this.applyMaterial();
      this.syncEyeLayers();
    },
    remove: function () {
      this.el.removeEventListener("object3dset", this._onApply);
      this.el.removeEventListener("materialtextureloaded", this._onApply);
      if (this.el.sceneEl) {
        this.el.sceneEl.removeEventListener("enter-vr", this._onEnterVr);
        this.el.sceneEl.removeEventListener("exit-vr", this._onExitVr);
      }
      try { if (this._dsTex) this._dsTex.dispose(); } catch (e) {}
    },
    tick: function () {
      if (this.data.eye === "left") {
        __xrDs._sessionTicks = (__xrDs._sessionTicks || 0) + 1;
        this.ensureXrEnabled();
      }
      var quest = this.isQuestBrowser();
      // Uploading the video texture on the flat page steals Quest's only WebGL consumer,
      // so the preview element stays blank while the shader draws nothing.
      if (__xrVideoTex && this.isImmersiveStereo() && !__xrDs.suspendBlit && !__xrDs.exiting
          && ((__xrDs.av1Known && __xrDs.av1 === true) || (quest && !!this.data.chroma))) {
        __xrVideoTex.needsUpdate = true;
      }
      var flatOverlay = false;
      if (this.isDesktopRole()) {
        if (this.isImmersiveStereo()) {
          if (this.video) this.video.classList.remove("xr-flat-preview");
          var offCanvas = document.getElementById("xr-ds-canvas");
          if (offCanvas) {
            offCanvas.classList.remove("xr-keyed-preview");
            offCanvas.style.cssText = "";
          }
        } else {
          // A fullscreen <video> takes the AV1 preview path on every browser, with Chroma
          // on or off: Quest would blank it on a WebGL upload, and PC would keep updating
          // a plane nobody can see.
          var videoFull = this.videoIsFullscreen();
          var showKeyed = quest && !!this.data.chroma && !videoFull;
          var showVideo = videoFull || (quest && !showKeyed && __xrDs.av1Known && __xrDs.av1 === true);
          flatOverlay = !!(showKeyed || showVideo);
          if (!showKeyed) {
            var offKeyed = document.getElementById("xr-ds-canvas");
            if (offKeyed) {
              offKeyed.classList.remove("xr-keyed-preview");
              offKeyed.style.cssText = "";
            }
          }
          if (this.video && !showKeyed) this.video.classList.toggle("xr-flat-preview", !!showVideo);
          if (showVideo) this._mode = "flat-video";
          if (this.el.object3D) this.el.object3D.visible = !flatOverlay;
        }
      }
      // Probe AV1 even with Chroma on — keyed AV1 still needs the full-frame blit.
      if (quest && this.video) xrWatchAv1(this.video);
      this.followHead();
      if (__xrDs.needsMaterialKick) {
        // The flat player ticks first. Leave the flag for a dome or the kick never reaches AR.
        if (!this.isDesktopRole()) __xrDs.needsMaterialKick = false;
        try { this.applyMaterial(); } catch (eKick) {}
      }
      var av1Immersive = quest && this.isImmersiveStereo()
        && !__xrDs.suspendBlit
        && __xrDs.av1Known && __xrDs.av1 === true;
      // HEVC chroma uses the same blit. The canvas readback stuttered, and the
      // video-texture chroma shader stays black on Quest (preview and AR).
      var questGpu = av1Immersive || (
        quest && this.isImmersiveStereo() && !__xrDs.suspendBlit && !__xrDs.exiting && !!this.data.chroma
      );
      var flatChroma = quest && this.isDesktopRole() && !this.isImmersiveStereo() && this.data.chroma
        && this.drawsSharedFrame() && !__xrDs.exiting && !__xrDs.suspendBlit && !this.videoIsFullscreen();
      if (flatChroma) {
        var prevRenderer = this.el.sceneEl && this.el.sceneEl.renderer;
        var previewFrame = xrKeyedPreviewCanvas(prevRenderer, this.video, this.chromaArgs());
        if (!previewFrame && !(__xrDs.av1Known && __xrDs.av1 === true)) {
          previewFrame = xrDrawDownscale(this.video, this.downscaleTarget(), this.chromaArgs(), "flat");
        }
        var keyedEl = document.getElementById("xr-ds-canvas");
        if (previewFrame && keyedEl && keyedEl.width > 16) {
          keyedEl.classList.add("xr-keyed-preview");
          keyedEl.style.position = "fixed";
          keyedEl.style.left = "0";
          keyedEl.style.top = "0";
          keyedEl.style.width = "100vw";
          keyedEl.style.height = "calc(100vh - 6.5rem)";
          keyedEl.style.maxHeight = "none";
          keyedEl.style.opacity = "1";
          keyedEl.style.zIndex = "2";
          keyedEl.style.objectFit = "contain";
          keyedEl.style.background = "#111";
          if (this.video) this.video.classList.remove("xr-flat-preview");
          this._mode = "canvas";
        } else {
          if (keyedEl) {
            keyedEl.classList.remove("xr-keyed-preview");
            keyedEl.style.cssText = "";
          }
          if (this.video) this.video.classList.add("xr-flat-preview");
          try { if (__xrVideoTex) __xrVideoTex.needsUpdate = false; } catch (eHold) {}
          this._mode = "flat-video";
        }
      } else if (questGpu && this.drawsSharedFrame()) {
        var renderer = this.el.sceneEl && this.el.sceneEl.renderer;
        var v = this.video;
        var t = v ? v.currentTime : -1;
        var blitSrc = xrVideoSrc(v);
        // Blit only when the decoder advances — tick is faster than the video.
        if (__xrDs.resolved && __xrDs.resolvedSrc === blitSrc && __xrDs.lastBlitTime === t) {
          this.applyAv1Resolve(__xrDs.resolved);
        } else {
          var resolved = xrBlitFullVideo(renderer, v);
          if (resolved) {
            __xrDs.resolved = resolved;
            __xrDs.resolvedSrc = blitSrc;
            __xrDs.lastBlitTime = t;
            this.applyAv1Resolve(resolved);
          } else if (__xrDs.resolved && __xrDs.resolvedSrc === blitSrc) {
            this.applyAv1Resolve(__xrDs.resolved);
          } else if (this.data.chroma) {
            var fallback = xrDrawDownscale(v, this.downscaleTarget(), this.chromaArgs(), "ar");
            if (fallback) this.applyPostAv1Canvas(fallback);
            else this.holdPreviewCanvas();
          }
        }
      } else if (questGpu && this.data.eye === "right" && __xrDs.resolved) {
        this.applyAv1Resolve(__xrDs.resolved);
      } else if (!flatOverlay && this.needsPostAv1Canvas() && this.drawsSharedFrame()) {
        var postSlot = this.isDesktopRole() ? "flat" : "ar";
        var postCanvas = xrDrawDownscale(this.video, this.downscaleTarget(), this.chromaArgs(), postSlot);
        if (postCanvas) this.applyPostAv1Canvas(postCanvas);
        else if (this._dsCanvas && this._dsSrc === xrVideoSrc(this.video)) this.applyPostAv1Canvas(this._dsCanvas);
      } else if (!flatOverlay && this._mode === "canvas" && this.drawsSharedFrame()) {
        this.refreshDownscaleCanvas(true);
      }
      try {
        var mesh = this.el.getObject3D("mesh");
        var frameBag = xrSlotBag(this.isDesktopRole() ? "flat" : "ar");
        var mat = mesh && mesh.material;
        var tex = (mat && mat.uniforms && mat.uniforms.src && mat.uniforms.src.value) || (mat && mat.map);
        var upload = this._mode === "canvas" ? true : (this._mode !== "av1rt" && this._mode !== "gpu");
        if (this._mode === "gpu" && tex) upload = true;
        if (this.video && this.video.classList.contains("xr-flat-preview")) upload = false;
        if (upload && tex) {
          tex.needsUpdate = true;
          if (this._mode === "canvas") frameBag.pendingUpload = false;
        }
        if (this.isDesktopRole() && this.el.object3D && !this.isImmersiveStereo()) {
          var keyedOn = false;
          try {
            var keyedNode = document.getElementById("xr-ds-canvas");
            keyedOn = !!(keyedNode && keyedNode.classList.contains("xr-keyed-preview"));
          } catch (eKeyVis) {}
          var videoOn = !!(this.video && this.video.classList.contains("xr-flat-preview"));
          this.el.object3D.visible = !(keyedOn || videoOn);
        }
      } catch (eTick) {}
      // Eye layers change only with the session, a material bind, or the dome mesh.
      // Those paths call syncEyeLayers; it is not polled here.
    },
    followHead: function () {
      if (this.isDesktopRole() || !this.isImmersiveStereo()) return;
      var sceneEl = this.el.sceneEl;
      var cam = sceneEl && sceneEl.camera;
      var obj = this.el.object3D;
      if (!cam || !obj) return;
      try {
        if (!this._seatPos) this._seatPos = new THREE.Vector3();
        cam.getWorldPosition(this._seatPos);
        obj.position.copy(this._seatPos);
        // AR's reference yaw is not VR's. Lock once to the headset heading so the
        // 180 opening is in front of the user instead of the previous session's -Z.
        if (!this.isArMode() && !this._yawLocked) {
          var xrRef = sceneEl.renderer && sceneEl.renderer.xr;
          var head = xrRef && xrRef.getCamera && xrRef.getCamera();
          var stereo = !!(xrRef && xrRef.isPresenting && head && head.cameras && head.cameras.length >= 2);
          if (stereo) {
            this._poseFrames = (this._poseFrames || 0) + 1;
            if (this._poseFrames >= 8) {
              if (!this._yawEuler) this._yawEuler = new THREE.Euler(0, 0, 0, "YXZ");
              this._yawEuler.setFromQuaternion(head.quaternion, "YXZ");
              this._lockedYaw = this._yawEuler.y;
              this._yawLocked = true;
              try {
                xrLog("dome-yaw", {
                  yaw: Math.round(this._lockedYaw * 180 / Math.PI),
                  frames: this._poseFrames
                });
              } catch (eYaw) {}
            }
          }
        }
        var yaw = (!this.isArMode() && this._yawLocked) ? (this._lockedYaw || 0) : 0;
        obj.rotation.set(0, yaw, 0);
        var dist = this.domeDistance();
        if (dist > 0) obj.translateZ(-dist);
      } catch (eFollow) {}
    },
    videoIsFullscreen: function () {
      return !!this.video && document.fullscreenElement === this.video;
    },
    isDesktopRole: function () {
      return this.data.role === "desktop" || this.data.eye === "both";
    },
    drawsSharedFrame: function () {
      if (this.data.eye === "right") return false;
      if (this.isImmersiveStereo() && this.isDesktopRole()) return false;
      if (!this.isImmersiveStereo() && !this.isDesktopRole()) return false;
      return true;
    },
    chromaArgs: function () {
      if (!this.data.chroma) return null;
      var key = "#00ff00";
      try { key = "#" + new THREE.Color(this.data.keyColor).getHexString(); } catch (eKey) {}
      return { keyColor: key, similarity: this.data.similarity, smoothness: this.data.smoothness };
    },
    // Show the current preview canvas until an AV1 blit exists. Returning with no
    // material is what left Enter VR black.
    holdPreviewCanvas: function () {
      var now = xrVideoSrc(this.video);
      if (__xrDs.resolved && __xrDs.resolvedSrc === now) {
        this.applyAv1Resolve(__xrDs.resolved);
        return true;
      }
      // drawImage of an AV1 <video> is the tile atlas, not the picture.
      if (__xrDs.av1Known && __xrDs.av1 === true) return false;
      var hold = (this._dsSrc === now) ? this._dsCanvas : null;
      if (!hold) {
        var flat = xrSlotBag("flat");
        if (flat.src === now && flat.canvas) hold = flat.canvas;
      }
      if (!hold) return false;
      this._dsCanvas = hold;
      this._dsSrc = now;
      this.applyCanvasVideo();
      return true;
    },
    isQuestBrowser: function () {
      try {
        return /OculusBrowser|Quest|Pacific/i.test(navigator.userAgent || "");
      } catch (e) {
        return false;
      }
    },
    domeZoom: function () {
      var z = Number(window.__xrZoom);
      if (!(z > 0)) z = 1;
      return Math.max(0.4, Math.min(1, z));
    },
    domeDistance: function () {
      var d = Number(window.__xrDist);
      if (!(d > 0)) return 0;
      return Math.max(0, Math.min(12, d));
    },
    // Arc Zoom packs the whole frame onto a shorter FOV. Dist (Skybox-style)
    // leaves the 180° shell alone and only moves it farther from the head.
    domeAngles: function () {
      var zoom = this.isDesktopRole() ? 1 : this.domeZoom();
      var span = Math.PI * zoom;
      return {
        phiLen: span,
        thetaLen: span,
        phiStart: (Math.PI * 1.5) - span / 2,
        thetaStart: (Math.PI - span) / 2
      };
    },
    // vr180 (equirect half sphere, the default) | fisheye (equidistant 180° circle per eye, Skybox
    // LR_180_FISHEYE) | flat (a flat screen in front, Full_SBS). Set by xr-app.js per clip.
    domeProjection: function () {
      var p = String(window.__xrProjection || "vr180");
      return (p === "fisheye" || p === "flat") ? p : "vr180";
    },
    // Flat screen: one eye's width / height (SBS halves the width). 16:9 until the video is known.
    flatEyeAspect: function () {
      var v = document.getElementById("chroma-stream");
      var w = v && v.videoWidth, h = v && v.videoHeight;
      if (!(w > 0 && h > 0)) return 16 / 9;
      if (this.data.sbs) w = w / 2;
      var a = w / h;
      return (a > 0.3 && a < 6) ? Math.round(a * 1000) / 1000 : 16 / 9;
    },
    // Equidistant fisheye: the half sphere maps onto the inscribed circle (radius 0.5 at 90° off axis).
    // Works from the sphere's own equirect UVs, so it keeps their (already correct) orientation and
    // the FOV zoom packing.
    applyFisheyeBaseUVs: function (geo) {
      var uv = geo.attributes.uv;
      var a = uv.array;
      for (var i = 0; i < a.length; i += 2) {
        var lon = (a[i] - 0.5) * Math.PI;
        var lat = (a[i + 1] - 0.5) * Math.PI;
        var x = Math.cos(lat) * Math.sin(lon);
        var y = Math.sin(lat);
        var z = Math.cos(lat) * Math.cos(lon);
        var theta = Math.acos(Math.max(-1, Math.min(1, z)));
        var r = theta / Math.PI;
        var phi = Math.atan2(y, x);
        a[i] = 0.5 + r * Math.cos(phi);
        a[i + 1] = 0.5 + r * Math.sin(phi);
      }
      uv.needsUpdate = true;
    },
    // A-Frame videosphere ignored phi-length → VR180 stretched to 360. Own the BufferGeometry.
    ensureDomeGeometry: function () {
      if (this.isDesktopRole()) return;
      var mesh = this.el.getObject3D("mesh");
      if (!mesh) return;
      var zoom = this.domeZoom();
      var proj = this.domeProjection();
      var geoKey = zoom + "|" + proj + (proj === "flat" ? "|" + this.flatEyeAspect() : "");
      var ready = mesh.geometry && mesh.geometry.userData && mesh.geometry.userData._xrHemi;
      if (ready && this._domeGeoReady && this._domeGeoKey === geoKey) return;
      try {
        var old = mesh.geometry;
        // Zoom 1 is a 180° hemisphere. Lower values pack the full frame into a smaller arc.
        var ang = this.domeAngles();
        var phiLen = ang.phiLen;
        var thetaLen = ang.thetaLen;
        var phiStart = ang.phiStart;
        var thetaStart = ang.thetaStart;
        var geo;
        if (proj === "flat") {
          // Screen at the dome radius, 80° wide at FOV 1 (the FOV slider shrinks it). The entity is
          // mirrored on X (scale -1 1 1, for the inward dome), so mirror the plane too: net unmirrored.
          var hfov = (80 * Math.PI / 180) * zoom;
          var sw = 2 * 20 * Math.tan(hfov / 2);
          var sh = sw / this.flatEyeAspect();
          geo = new THREE.PlaneGeometry(sw, sh, 1, 1);
          geo.scale(-1, 1, 1);
          geo.translate(0, 0, -20);
        } else {
          geo = new THREE.SphereGeometry(20, 80, 60, phiStart, phiLen, thetaStart, thetaLen);
          if (proj === "fisheye") this.applyFisheyeBaseUVs(geo);
        }
        geo.userData._xrHemi = true;
        mesh.geometry = geo;
        if (old && old !== geo) {
          try { old.dispose(); } catch (e0) {}
        }
        // Keep A-Frame's geometry component in sync so it does not regenerate a 360° sphere.
        try {
          if (this.el.components.geometry) {
            this.el.components.geometry.geometry = geo;
            var gd = this.el.components.geometry.data;
            gd.phiStart = phiStart * 180 / Math.PI;
            gd.phiLength = phiLen * 180 / Math.PI;
            gd.thetaStart = thetaStart * 180 / Math.PI;
            gd.thetaLength = thetaLen * 180 / Math.PI;
            gd.radius = 20;
          }
        } catch (eSync) {}
        // Negative X = inward-facing + correct equirect UV orientation for VR180.
        this.el.object3D.scale.set(-1, 1, 1);
        try { this.el.setAttribute("scale", "-1 1 1"); } catch (eAttr) {}
        this._domeGeoReady = true;
        this._domeGeoKey = geoKey;
        mesh.traverse(function (node) {
          if (node.geometry && node.geometry.userData) {
            delete node.geometry.userData._xrBaseUv;
          }
        });
        this.applySbsUVs();
      } catch (e) {}
    },
    maxWebGLTextureSize: function () {
      var maxTex = 4096;
      try {
        var r = this.el.sceneEl && this.el.sceneEl.renderer;
        if (r && r.capabilities && r.capabilities.maxTextureSize) {
          maxTex = r.capabilities.maxTextureSize;
        }
      } catch (e) {}
      // Headroom — drivers often fail video uploads at the exact max.
      var limit = Math.max(512, maxTex - 64);
      // Quest 3 max texture is 8192+. 6K SBS already plays natively; only 8K needs a shrink.
      // Cap the native path at 6144 so 6K stays a video texture (AR can show it).
      if (this.isQuestBrowser()) limit = Math.min(limit, 6144);
      return limit;
    },
    downscaleTarget: function () {
      var maxTex = 4096;
      try {
        var r = this.el.sceneEl && this.el.sceneEl.renderer;
        if (r && r.capabilities && r.capabilities.maxTextureSize) {
          maxTex = r.capabilities.maxTextureSize;
        }
      } catch (e) {}
      // Quest 3 can upload a 4096 canvas in AR. 1536 was crushing both clips and still blanked AR.
      var cap = this.isQuestBrowser() ? 4096 : Math.max(512, maxTex - 64);
      return Math.min(cap, Math.max(512, maxTex - 64));
    },
    setTexNote: function (msg) {
      try { window.__xrTexNote = msg || ""; } catch (e) {}
      var el = document.getElementById("xr-tex-note");
      if (!el) return;
      if (msg) {
        el.hidden = false;
        el.textContent = msg;
      } else {
        el.hidden = true;
        el.textContent = "";
      }
    },
    // Quest/PC: huge SBS exceeds reliable WebGL video tex size → shared canvas texture.
    refreshDownscaleCanvas: function (onlyUpdate) {
      var video = this.video;
      if (!video) return null;
      if (!video.videoWidth) {
        if (!onlyUpdate && video.readyState >= 1) {
          this.setTexNote("No decoded frames yet — codec may be unsupported here");
        }
        return null;
      }
      var slot = this.isDesktopRole() ? "flat" : "ar";
      var limit = this.maxWebGLTextureSize();
      var needsScale = video.videoWidth > limit || video.videoHeight > limit;
      // Chroma is a GPU key. This canvas is only a size shrink, never a pixel readback.
      if (!needsScale) {
        if (!onlyUpdate) this.setTexNote("");
        try { if (video) video.classList.remove("xr-pip"); } catch (e0) {}
        return null;
      }
      var srcNow = xrVideoSrc(video);
      if (!this.drawsSharedFrame()) {
        var existingBag = xrSlotBag(slot);
        var existing = (existingBag.src === srcNow) ? existingBag.canvas : null;
        if (!existing && slot === "ar") {
          var flatBag = xrSlotBag("flat");
          if (flatBag.src === srcNow) existing = flatBag.canvas;
        }
        this._dsCanvas = existing || null;
        this._dsSrc = existing ? srcNow : "";
        return this._dsCanvas;
      }
      var target = this.downscaleTarget();
      var canvas = xrDrawDownscale(video, target, this.chromaArgs(), slot);
      if (!canvas && slot === "ar") {
        var flatOk = xrSlotBag("flat");
        if (flatOk.src === srcNow && flatOk.canvas) {
          canvas = flatOk.canvas;
          // Dome samples the live preview canvas when the immersive copy fails.
          xrSlotBag("ar").pendingUpload = true;
        }
      }
      if (canvas) {
        this._dsCanvas = canvas;
        this._dsSrc = srcNow;
      } else if (this._dsSrc !== srcNow) {
        this._dsCanvas = null;
        this._dsSrc = "";
      }
      if (!canvas) {
        try { video.classList.add("xr-pip"); } catch (e2) {}
        if (!onlyUpdate) this.setTexNote("8K WebGL downscale failed — HTML preview");
        return null;
      }
      if (!onlyUpdate) {
        try { video.classList.remove("xr-pip"); } catch (e5) {}
        this.setTexNote(
          "Downscaling "
          + video.videoWidth + "×" + video.videoHeight
          + " → " + canvas.width + "×" + canvas.height
        );
      }
      return canvas;
    },
    // three allocates a canvas texture once, at its first size, and never grows it. The
    // shared canvas jumps from 1280 (chroma preview) to 4096 (plain clip), and those frames
    // no longer fit: black preview, blank dome. dispose() makes three allocate again.
    resetCanvasTexture: function (sizeKey) {
      var comp = this.el.components && this.el.components.material;
      var mat = comp && comp.material;
      var map = mat && mat.map;
      if (!map || !sizeKey) return;
      var from = map.userData._xrSize;
      if (from === sizeKey) return;
      map.userData._xrSize = sizeKey;
      try { map.dispose(); } catch (eDisp) {}
      map.needsUpdate = true;
      mat.needsUpdate = true;
      if (!from) return;
      try {
        xrLog("canvas-tex-reset", { role: this.data.role, eye: this.data.eye, from: from, to: sizeKey, presenting: !!xrIsPresenting() });
      } catch (eLog) {}
    },
    applyCanvasVideo: function () {
      this.ensureDomeGeometry();
      this.applySbsUVs();
      var canvas = this._dsCanvas;
      var src = (canvas && canvas.id) ? ("#" + canvas.id) : (this.isDesktopRole() ? "#xr-ds-canvas" : "#xr-ds-ar");
      var sizeKey = canvas ? (canvas.width + "x" + canvas.height) : "";
      var chromaOn = !!this.data.chroma;
      if (this._mode === "canvas" && this._canvasSrc === src && this._canvasSize === sizeKey) return true;
      this._mode = "canvas";
      this._canvasSrc = src;
      this._canvasSize = sizeKey;
      // A-Frame canvas material. Chroma alpha is punched in the canvas (the VideoTexture shader stays black on Quest).
      try {
        this.el.setAttribute("material", {
          shader: "flat",
          src: src,
          color: "#ffffff",
          side: "double",
          transparent: chromaOn,
          opacity: 1,
          depthWrite: !chromaOn,
          alphaTest: chromaOn ? 0.08 : 0,
          npot: true
        });
      } catch (e) {}
      try {
        var mesh = this.el.getObject3D("mesh");
        if (mesh && mesh.material && mesh.material.map) mesh.material.map.needsUpdate = true;
      } catch (e2) {}
      this.restoreAFrameMaterial();
      this.resetCanvasTexture(sizeKey);
      if (this.isDesktopRole() && this.el.object3D && !this.isImmersiveStereo()) {
        this.el.object3D.visible = true;
      }
      this.syncEyeLayers();
      return true;
    },
    needsPostAv1Canvas: function () {
      // After an AV1 blit, Quest VideoTexture stays black for the rest of the page.
      // Use a 2D canvas copy (A-Frame flat/chroma material) for flat + immersive.
      if (!this.isQuestBrowser() || !__xrDs.sawAv1Tex) return false;
      if (__xrDs.exiting || __xrDs.suspendBlit) return false;
      if (__xrDs.av1Known && __xrDs.av1 === true) return false;
      // Immersive chroma is the blit shader. A per-frame canvas readback is what stuttered HEVC.
      if (this.data.chroma && this.isImmersiveStereo()) return false;
      if (this.isDesktopRole()) return !this.isImmersiveStereo();
      return this.isImmersiveStereo();
    },
    applyPostAv1Canvas: function (canvas) {
      if (!canvas) return false;
      this._dsCanvas = canvas;
      // A-Frame canvas material — ShaderMaterial on the flat preview was black on Quest.
      this.applyCanvasVideo();
      var video = this.video;
      var src = (video && (video.currentSrc || video.src)) || "";
      if (video && video.videoWidth) {
        this.setTexNote("post-AV1 canvas " + video.videoWidth + "×" + video.videoHeight
          + (this.data.chroma ? " + chroma" : ""));
      }
      // Tick calls this every frame. One line per role/eye/size/clip, or the ring
      // fills with duplicates and drops enter-vr.
      var sig = (this.data.role || "") + "|" + (this.data.eye || "") + "|"
        + canvas.width + "x" + canvas.height + "|" + (this.data.chroma ? "1" : "0") + "|" + src;
      if (this._postAv1Log === sig) return true;
      this._postAv1Log = sig;
      try { xrLog("post-av1-canvas", { role: this.data.role, eye: this.data.eye, w: canvas.width, h: canvas.height }); } catch (eL) {}
      return true;
    },
    // One line per check, so the first VR after AR can be compared with the second.
    // The dome and blit fields separate "not drawn" from "drawn with a black frame".
    // The first VR after AR starts with xr.enabled false, so three never renders through
    // the headset cameras: black, with no head tracking. /xr does not cause it (HEVC with
    // no blit does the same). A-Frame clears the flag just before exit-vr, and exit-vr
    // sets __xrDs.exiting, so this never turns XR back on during teardown.
    ensureXrEnabled: function () {
      var renderer = this.el.sceneEl && this.el.sceneEl.renderer;
      var xr = renderer && renderer.xr;
      if (!xr || !xr.isPresenting || xr.enabled || __xrDs.exiting || __xrDs.blitting) return;
      xr.enabled = true;
      __xrDs._xrFixes = (__xrDs._xrFixes || 0) + 1;
      if (__xrDs._xrFixes <= 3) {
        try {
          xrLog("xr-enabled-fixed", { ticks: __xrDs._sessionTicks || 0, n: __xrDs._xrFixes, ar: this.isArMode() });
        } catch (eLog) {}
      }
    },
    applyAv1Resolve: function (tex) {
      this.ensureDomeGeometry();
      var zoom = this.isDesktopRole() ? 1 : this.domeZoom();
      if (this._uvZoom !== zoom || this._uvEyeApplied !== this.data.eye) {
        this.applySbsUVs();
        this._uvZoom = zoom;
        this._uvEyeApplied = this.data.eye;
      }
      var mesh = this.el.getObject3D("mesh");
      if (!mesh || !tex) return;
      // Sample the blitted full frame (not the Quest AV1 tile atlas). Optional GPU key.
      var chromaOn = !!this.data.chroma;
      var keyCol = new THREE.Color("#00ff00");
      try { keyCol = new THREE.Color(this.data.keyColor); } catch (eKey) {}
      if (!this._av1Mat) {
        this._av1Mat = new THREE.ShaderMaterial({
          uniforms: {
            tex: { value: tex },
            keyColor: { value: keyCol },
            similarity: { value: this.data.similarity },
            smoothness: { value: this.data.smoothness },
            chromaEnabled: { value: chromaOn ? 1.0 : 0.0 }
          },
          vertexShader: "varying vec2 vUv; void main(){ vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }",
          fragmentShader: [
            "uniform sampler2D tex;",
            "uniform vec3 keyColor;",
            "uniform float similarity;",
            "uniform float smoothness;",
            "uniform float chromaEnabled;",
            "varying vec2 vUv;",
            "void main(){",
            "  vec4 videoColor = texture2D(tex, vUv);",
            "  if (chromaEnabled < 0.5) { gl_FragColor = videoColor; return; }",
            "  float cr = 0.5 * videoColor.r - 0.4187 * videoColor.g - 0.0813 * videoColor.b;",
            "  float cb = -0.1687 * videoColor.r - 0.3313 * videoColor.g + 0.5 * videoColor.b;",
            "  float keyCr = 0.5 * keyColor.r - 0.4187 * keyColor.g - 0.0813 * keyColor.b;",
            "  float keyCb = -0.1687 * keyColor.r - 0.3313 * keyColor.g + 0.5 * keyColor.b;",
            "  float dist = sqrt((cr - keyCr) * (cr - keyCr) + (cb - keyCb) * (cb - keyCb));",
            "  float blend = smoothstep(similarity, similarity + smoothness, dist);",
            // Key colour pure black = luma key (a chroma key cannot separate black from greys/whites).
            // Luma is taken back to ~sRGB so the thresholds match the canvas path (15..28 / 255).
            "  if (max(keyColor.r, max(keyColor.g, keyColor.b)) < 0.004) blend = smoothstep(0.06, 0.11, pow(max(dot(videoColor.rgb, vec3(0.299, 0.587, 0.114)), 0.0), 1.0 / 2.2));",
            "  gl_FragColor = vec4(videoColor.rgb * blend, blend);",
            "}"
          ].join("\n"),
          side: THREE.DoubleSide,
          toneMapped: false,
          transparent: chromaOn,
          premultipliedAlpha: chromaOn,
          depthWrite: !chromaOn,
          alphaTest: 0
        });
      } else {
        this._av1Mat.uniforms.tex.value = tex;
        this._av1Mat.uniforms.keyColor.value.copy(keyCol);
        this._av1Mat.uniforms.similarity.value = this.data.similarity;
        this._av1Mat.uniforms.smoothness.value = this.data.smoothness;
        this._av1Mat.uniforms.chromaEnabled.value = chromaOn ? 1.0 : 0.0;
        this._av1Mat.transparent = chromaOn;
        this._av1Mat.premultipliedAlpha = chromaOn;
        this._av1Mat.depthWrite = !chromaOn;
        this._av1Mat.alphaTest = 0;
      }
      var mat = this._av1Mat;
      this._gpuSig = "";
      if (this._mode !== "av1rt" || mesh.material !== mat) {
        mesh.traverse(function (node) {
          if (!node.isMesh) return;
          node.material = mat;
        });
      }
      if (this._mode !== "av1rt") {
        var video = this.video;
        this.setTexNote("AV1 full frame " + (video && video.videoWidth ? video.videoWidth : "?")
          + "×" + (video && video.videoHeight ? video.videoHeight : "?")
          + (chromaOn ? " + chroma" : ""));
        this._mode = "av1rt";
        this.syncEyeLayers();
      } else {
        this._mode = "av1rt";
      }
    },
    eyeLayer: function () {
      if (this.data.eye === "left") return 1;
      if (this.data.eye === "right") return 2;
      return 0;
    },
    isImmersiveStereo: function () {
      var sceneEl = this.el.sceneEl;
      if (!sceneEl) return false;
      try {
        if (sceneEl.is && (sceneEl.is("vr-mode") || sceneEl.is("ar-mode"))) return true;
      } catch (e) {}
      try {
        var xr = sceneEl.renderer && sceneEl.renderer.xr;
        if (xr && xr.isPresenting) return true;
      } catch (e2) {}
      return false;
    },
    applySbsUVs: function (eyeOverride) {
      var mesh = this.el.getObject3D("mesh");
      if (!mesh) return;
      var eye = eyeOverride || this.data.eye;
      var sbs = !!(this.data.sbs && !this.isDesktopRole());
      mesh.traverse(function (node) {
        if (!node.isMesh || !node.geometry || !node.geometry.attributes || !node.geometry.attributes.uv) return;
        var geo = node.geometry;
        if (!geo.userData) geo.userData = {};
        var uv = geo.attributes.uv;
        if (!geo.userData._xrBaseUv) {
          geo.userData._xrBaseUv = Float32Array.from(uv.array);
        }
        var base = geo.userData._xrBaseUv;
        var arr = uv.array;
        var u0 = 0;
        var uSpan = 1;
        if (sbs && eye === "left") uSpan = 0.5;
        else if (sbs && eye === "right") { u0 = 0.5; uSpan = 0.5; }
        for (var i = 0; i < arr.length; i += 2) {
          var u = base[i];
          var v = base[i + 1];
          arr[i] = u0 + uSpan * u;
          arr[i + 1] = v;
        }
        uv.needsUpdate = true;
      });
    },
    isArMode: function () {
      try {
        var sceneEl = this.el.sceneEl;
        return !!(sceneEl && sceneEl.is && sceneEl.is("ar-mode"));
      } catch (e) {
        return false;
      }
    },
    syncEyeLayers: function () {
      // Stereo VR: left dome on layer 1, right dome on layer 2. three.js WebXR enables
      // layer 1 only on the left eye camera and layer 2 only on the right one, so each
      // eye draws its own dome. The XR cameras are never edited here; their defaults
      // are what makes this work, and nothing carries over from an AR session.
      // Enter AR uses the same layers (each eye its own half over passthrough). Loop Segments build 345
      // had kept AR mono because layers 1/2 blanked Quest AR video while the code still edited the XR
      // cameras by hand; build 406 stopped that, and 3D AR passed on Quest 3 (2026-11-22, both pages).
      // SBS off and not-yet-presenting: layer 0, left dome only.
      var mesh = this.el.getObject3D("mesh");
      var immersive = this.isImmersiveStereo();
      var desktop = this.isDesktopRole();
      var isAR = this.isArMode();
      var presenting = false;
      try {
        var sceneEl = this.el.sceneEl;
        presenting = !!(sceneEl && sceneEl.renderer && sceneEl.renderer.xr && sceneEl.renderer.xr.isPresenting);
      } catch (e0) {}
      var stereo = !desktop && immersive && presenting && !!this.data.sbs;
      var layerBit = stereo ? this.eyeLayer() : 0;
      if (mesh) {
        mesh.traverse(function (node) {
          if (node && node.layers) node.layers.set(layerBit);
        });
      }
      if (this.el.object3D) this.el.object3D.layers.set(layerBit);
      var show;
      if (desktop) {
        // Flat a-video: PC / magic-window only. The HTML preview covers the page except
        // the bottom strip; leaving the plane on paints a second copy in that strip.
        show = !immersive;
        if (show && this.isQuestBrowser()) {
          var flatVid = !!(this.video && this.video.classList.contains("xr-flat-preview"));
          var keyedPrev = false;
          try {
            var keyedNode = document.getElementById("xr-ds-canvas");
            keyedPrev = !!(keyedNode && keyedNode.classList.contains("xr-keyed-preview"));
          } catch (ePlane) {}
          if (flatVid || keyedPrev) show = false;
        }
      } else if (this.data.eye === "right") {
        show = stereo;
      } else {
        // Domes are immersive only (an always-on left dome overlays the flat screen).
        show = immersive;
      }
      if (this.el.object3D) this.el.object3D.visible = show;
      var sig = layerBit + "|" + (show ? 1 : 0) + "|" + (isAR ? 1 : 0);
      if (!desktop && this._eyeLayerSig !== sig) {
        this._eyeLayerSig = sig;
        try { xrLog("eye-layers", { eye: this.data.eye, layer: layerBit, visible: show, ar: isAR }); } catch (eLog) {}
      }
    },
    bindMaterial: function (mat) {
      var mesh = this.el.getObject3D("mesh");
      if (!mesh || !mat) return false;
      mesh.traverse(function (node) {
        if (!node.isMesh) return;
        node.material = mat;
        try { delete node.onBeforeRender; } catch (eHook) {}
      });
      if (this.el.components.material) {
        this.el.components.material.material = mat;
      }
      this.syncEyeLayers();
      return true;
    },
    // AV1 puts a ShaderMaterial on the mesh directly. A later setAttribute("material")
    // with the same flat/chroma schema is a no-op, so the dome stays on the blit RT
    // and the next HEVC clip looks blank. Put A-Frame's material back on the mesh.
    restoreAFrameMaterial: function () {
      if (!(__xrDs.av1Known && __xrDs.av1 === false)) return false;
      var comp = this.el.components && this.el.components.material;
      var mat = comp && comp.material;
      if (!mat || mat === this._av1Mat) return false;
      var mesh = this.el.getObject3D("mesh");
      if (!mesh) return false;
      var av1Mat = this._av1Mat;
      var stuck = this._mode === "av1rt";
      mesh.traverse(function (node) {
        if (node.isMesh && av1Mat && node.material === av1Mat) stuck = true;
      });
      if (!stuck && mesh.material !== av1Mat) return false;
      try { if (mat.map) mat.map.needsUpdate = true; } catch (eMap) {}
      return this.bindMaterial(mat);
    },
    applyNativeVideo: function () {
      this._mode = "native";
      this._gpuSig = "";
      this.ensureDomeGeometry();
      this.applySbsUVs();
      // Desktop: keep A-Frame's own video material (VideoTexture MeshBasic was black on PC).
      // Domes (immersive-only callers): same attribute path once session starts.
      try {
        this.el.setAttribute("material", {
          shader: "flat",
          src: "#chroma-stream",
          color: "#ffffff",
          side: "double",
          transparent: false,
          npot: true
        });
      } catch (e) {}
      this.restoreAFrameMaterial();
      // Ensure flat screen is on after material bind (dome thrash used to leave it hidden/black).
      if (this.isDesktopRole() && this.el.object3D && !this.isImmersiveStereo()) {
        this.el.object3D.visible = true;
      }
      this.syncEyeLayers();
      return true;
    },
    applyGpuChroma: function (canvas) {
      this.ensureDomeGeometry();
      this.applySbsUVs();
      var src = (canvas && canvas.id) ? ("#" + canvas.id) : "#chroma-stream";
      var sizeKey = canvas ? (canvas.width + "x" + canvas.height) : "video";
      var key = "#00ff00";
      try { key = "#" + new THREE.Color(this.data.keyColor).getHexString(); } catch (eK) {}
      var sig = src + "|" + sizeKey + "|" + key + "|" + this.data.similarity + "|" + this.data.smoothness;
      if (this._gpuSig === sig && (this._mode === "gpu" || (canvas && this._mode === "canvas"))) return true;
      this._gpuSig = sig;
      this._dsCanvas = canvas || null;
      this._mode = canvas ? "canvas" : "gpu";
      this._canvasSrc = src;
      this._canvasSize = sizeKey;
      try {
        this.el.setAttribute("material", {
          shader: "xr-chroma",
          src: src,
          keyColor: key,
          similarity: this.data.similarity,
          smoothness: this.data.smoothness,
          side: "double",
          transparent: true,
          opacity: 1,
          depthWrite: false,
          alphaTest: 0.08,
          npot: true
        });
      } catch (e) {}
      try {
        var mesh = this.el.getObject3D("mesh");
        if (mesh && mesh.material) {
          mesh.material.transparent = true;
          mesh.material.depthWrite = false;
          mesh.material.toneMapped = false;
          if ("alphaTest" in mesh.material) mesh.material.alphaTest = 0.08;
        }
      } catch (e2) {}
      if (!canvas) this.setTexNote("");
      this.restoreAFrameMaterial();
      if (this.isDesktopRole() && this.el.object3D && !this.isImmersiveStereo()) {
        this.el.object3D.visible = true;
      }
      this.syncEyeLayers();
      return true;
    },
    applyMaterial: function () {
      // Domes must not touch A-Frame's shared video material until immersive.
      // Otherwise they thrash #chroma-stream and the PC flat a-video goes black.
      if (!this.isDesktopRole() && !this.isImmersiveStereo()) {
        this.syncEyeLayers();
        return;
      }
      this.ensureDomeGeometry();
      var mesh = this.el.getObject3D("mesh");
      if (!mesh) {
        if (this._retries++ < 100) setTimeout(this._onApply, 50);
        return;
      }
      this.syncEyeLayers();
      // The browser player owns the video. Exiting fullscreen rebinds the preview.
      if (this.isDesktopRole() && this.videoIsFullscreen()) return;
      // Flat AV1 preview is the <video> element. A canvas copy is the tile atlas,
      // and a WebGL upload here blanks that element.
      if (this.isDesktopRole() && !this.isImmersiveStereo() && this.isQuestBrowser()
          && __xrDs.av1Known && __xrDs.av1 === true && !this.data.chroma) {
        return;
      }
      if (this.isDesktopRole() && !this.isImmersiveStereo() && this.isQuestBrowser()
          && this.data.chroma && this.drawsSharedFrame()) {
        var rendererP = this.el.sceneEl && this.el.sceneEl.renderer;
        var preview = xrKeyedPreviewCanvas(rendererP, this.video, this.chromaArgs());
        if (!preview && !(__xrDs.av1Known && __xrDs.av1 === true)) {
          preview = xrDrawDownscale(this.video, this.downscaleTarget(), this.chromaArgs(), "flat");
        }
        if (preview) this.applyPostAv1Canvas(preview);
        return;
      }
      // Quest dome: AV1, and HEVC when chroma is on, sample the blit (GPU key).
      var srcNowMat = xrVideoSrc(this.video);
      var questDomeGpu = this.isQuestBrowser() && !this.isDesktopRole() && !__xrDs.suspendBlit
        && ((__xrDs.av1Known && __xrDs.av1 === true) || !!this.data.chroma);
      if (questDomeGpu && __xrDs.resolved && __xrDs.resolvedSrc === srcNowMat) {
        this.applyAv1Resolve(__xrDs.resolved);
        return;
      }
      if (questDomeGpu) {
        this.holdPreviewCanvas();
        return;
      }
      // Quest VideoTexture stays black once this session has blitted AV1.
      if (this.needsPostAv1Canvas()) {
        if (this.drawsSharedFrame()) {
          var postSlot2 = this.isDesktopRole() ? "flat" : "ar";
          var postCanvas = xrDrawDownscale(this.video, this.downscaleTarget(), this.chromaArgs(), postSlot2);
          if (postCanvas && this.applyPostAv1Canvas(postCanvas)) return;
          if (this._dsCanvas && this._dsSrc === xrVideoSrc(this.video) && this.applyPostAv1Canvas(this._dsCanvas)) return;
        } else {
          this.holdPreviewCanvas();
        }
        return;
      }
      if (this.data.chroma) {
        if (this.isQuestBrowser()) {
          // xr-chroma on a Quest video texture stays black. Key into a canvas
          // and bind A-Frame's flat material. The headset already returned above.
          if (this.drawsSharedFrame()) {
            var keyed = xrDrawDownscale(this.video, this.downscaleTarget(), this.chromaArgs(), this.isDesktopRole() ? "flat" : "ar");
            if (keyed && this.applyPostAv1Canvas(keyed)) return;
          } else if (this.holdPreviewCanvas()) return;
          this.applyNativeVideo();
          return;
        }
        var scaled = null;
        var video = this.video;
        if (video && video.videoWidth) {
          var limit = this.maxWebGLTextureSize();
          if (video.videoWidth > limit || video.videoHeight > limit) {
            scaled = this.refreshDownscaleCanvas(false);
          }
        }
        this.applyGpuChroma(scaled);
        return;
      }
      // 8K / huge SBS: downscale into canvas so WebGL can upload (native video tex → black).
      var dsTex = this.refreshDownscaleCanvas(false);
      if (dsTex) {
        this.applyCanvasVideo();
        return;
      }
      this.applyNativeVideo();
    },
    applyShader: function () {
      this.applyMaterial();
    }
  });

  // Quest often re-injects a gaze fuse ring (center donut). Strip it on load / enter-VR.
  AFRAME.registerComponent("no-gaze-cursor", {
    init: function () {
      var sceneEl = this.el;
      function kill() {
        try {
          sceneEl.querySelectorAll("a-cursor, [cursor]").forEach(function (el) {
            if (el.parentNode) el.parentNode.removeChild(el);
          });
          var camEl = sceneEl.camera && sceneEl.camera.el;
          if (camEl) {
            camEl.querySelectorAll("a-cursor, [cursor]").forEach(function (el) {
              if (el.parentNode) el.parentNode.removeChild(el);
            });
            if (camEl.components && camEl.components.cursor) {
              try { camEl.removeAttribute("cursor"); } catch (e) {}
            }
          }
        } catch (e) {}
      }
      this._kill = kill;
      sceneEl.addEventListener("loaded", kill);
      sceneEl.addEventListener("enter-vr", kill);
      sceneEl.addEventListener("exit-vr", kill);
      setTimeout(kill, 0);
      setTimeout(kill, 500);
    },
    tick: function () {
      // Cheap: only act if a cursor node crept back in.
      if (this.el.querySelector("a-cursor, [cursor]")) this._kill();
    },
    remove: function () {
      var sceneEl = this.el;
      if (!this._kill) return;
      sceneEl.removeEventListener("loaded", this._kill);
      sceneEl.removeEventListener("enter-vr", this._kill);
      sceneEl.removeEventListener("exit-vr", this._kill);
    }
  });

  AFRAME.registerComponent("env-toggle", {
    init: function () {
      var sky = document.querySelector("#virtual-sky");
      var sceneEl = this.el.sceneEl;
      var hudEl = this.el;
      var isPassthrough = false;
      function immersiveNow() {
        try {
          return !!(sceneEl && sceneEl.is && (sceneEl.is("vr-mode") || sceneEl.is("ar-mode")));
        } catch (e) {
          return false;
        }
      }
      function syncHudVisible() {
        var ar = false;
        try { ar = !!(sceneEl && sceneEl.is && sceneEl.is("ar-mode")); } catch (e) {}
        // Enter AR is already passthrough — hide the green toggle there (VR-only).
        var on = immersiveNow() && !ar;
        try { hudEl.setAttribute("visible", on ? "true" : "false"); } catch (e2) {}
        if (hudEl.object3D) hudEl.object3D.visible = on;
      }
      function applyPassthrough(on) {
        isPassthrough = !!on;
        if (isPassthrough) {
          if (sky) sky.setAttribute("visible", "false");
          if (sceneEl) {
            try { sceneEl.setAttribute("background", "transparent: true"); } catch (e) {}
            if (sceneEl.renderer) sceneEl.renderer.setClearColor("#000", 0);
          }
          var t1 = document.querySelector("#btn-text");
          if (t1) t1.setAttribute("value", "VR Void");
        } else {
          if (sky) sky.setAttribute("visible", "true");
          if (sceneEl) {
            try { sceneEl.setAttribute("background", "color: #0a0a0a; transparent: false"); } catch (e) {}
            if (sceneEl.renderer) sceneEl.renderer.setClearColor("#000", 1);
          }
          var t0 = document.querySelector("#btn-text");
          if (t0) t0.setAttribute("value", "Passthrough");
        }
      }
      var lastToggleMs = 0;
      function toggle() {
        if (!immersiveNow()) return;
        var now = Date.now();
        if (now - lastToggleMs < 280) return;
        lastToggleMs = now;
        applyPassthrough(!isPassthrough);
      }
      this.el.addEventListener("click", toggle);
      this.el.addEventListener("triggerdown", toggle);
      if (sceneEl) {
        sceneEl.addEventListener("enter-vr", function () {
          syncHudVisible();
          function apply() {
            var ar = !!(sceneEl.is && sceneEl.is("ar-mode"));
            applyPassthrough(ar);
          }
          // The first VR session after AR can run before the clear color flips back.
          apply();
          setTimeout(apply, 50);
          setTimeout(apply, 300);
        });
        sceneEl.addEventListener("exit-vr", function () {
          applyPassthrough(false);
          syncHudVisible();
        });
      }
      syncHudVisible();
    }
  });

  // For the hand poses below: pos(name) = the joint's position this frame, or null when untracked.
  function handJointReader(frame, refSpace, hand) {
    return function pos(name) {
      var joint = hand.get ? hand.get(name) : null;
      if (!joint) return null;
      var pose = frame.getJointPose(joint, refSpace);
      return pose ? pose.transform.position : null;
    };
  }
  function jointDist(a, b) {
    var dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z;
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
  }
  // Two decimals, for the measurements the gestures log.
  function round2(v) { return Math.round(v * 100) / 100; }

  /*
   * Hand tracking in Enter VR / Enter AR (Quest hands, no controllers).
   * - Requests the optional WebXR "hand-tracking" feature. With it Quest exposes the hands as
   *   tracked-pointer input sources, and a thumb-index pinch fires the session "select" event the
   *   pages already map to play/pause (the same path as the controller trigger).
   * - Thumbs down held on either hand (window.__xrHandExitHoldMs, default 1000 ms) ends the
   *   immersive session: Quest Browser's 2D window comes back. A ring in front of the eyes fills
   *   while held. Other Quest apps: Quest's own system gesture (look at the palm, pinch) opens the
   *   universal menu, and it works inside WebXR too.
   * - Both thumbs up held (same hold time) switch pinch-only on / off (window.__xrHandPinchOnly):
   *   pinches keep playing / pausing but a thumbs down no longer exits. The ring fills amber, then
   *   flashes amber (pinch-only) or green (all gestures).
   * - Gun shape (index and middle finger forward, thumb up, the rest curled) held on either hand
   *   (window.__xrHandPowerHoldMs, default 2000 ms) = leave VR / AR, close our tabs and
   *   turn the headset's proximity sensor on (it then sleeps when taken off; off again at the next
   *   wake-up) and switch its Wi-Fi off. A page cannot do that, so it leaves window.__xrPowerRequest
   *   ("power": it used to press the power button) and window.__xrPowerKind ("gun") for quest_tools'
   *   Watch-QuestXrLock.ps1, which reads them over DevTools.
   *   The ring fills purple, then flashes purple (asked) or red (no watcher has looked at this page
   *   for 20 s, window.__xrPowerSeen: nothing sent). A thumbs down on the other hand (exit) wins.
   *   Off in pinch-only, or with window.__xrHandPower = false. Logged as hand-power.
   * - Inverted gun (the same, hand rolled over: thumb pointing down), same hold = leave VR / AR,
   *   close our tabs; the proximity sensor and Wi-Fi are left as they are
   *   (window.__xrPowerKind = "inverted"). The ring is blue instead of purple.
   * - Double pinch = Enter AR, triple pinch = Enter VR, as on the 2D page: the session ends and the
   *   other mode starts (the mode you are in does nothing). Hand pinches are held back from the
   *   pages until none follows within window.__xrMultiPinchMs (600 ms), so a single pinch's play /
   *   pause comes 600 ms late; 2+ pinches never reach them. A pinch's session "select" is a user
   *   gesture, which the new session needs (a hand pose is not). Controller triggers, pinch-only
   *   and window.__xrHandSwitch = false pass pinches straight through. If the browser refuses the
   *   new session, the 2D page is left, where a double / triple pinch enters AR / VR.
   * - Spider-Man (index and little finger out, middle and ring wrapped) / two fingers out (index,
   *   middle; ring and little wrapped), the thumb folded over the wrapped fingers in both, any
   *   direction, either hand = volume up / down by 0.1. A thumb sticking out (gun, relaxed hand)
   *   never matches. The first step comes after window.__xrHandVolumeHoldMs (400 ms), then one
   *   every window.__xrHandVolumeRepeatMs (400 ms) while held. The ring shows the level in cyan
   *   (red, full = muted) and stays ~0.8 s after the last step. Goes through the page's
   *   window.__xrStepVolume, else its #xr-volume slider (input event, so it is saved), else the
   *   <video>. Off in pinch-only, or with window.__xrHandVolume = false. Logged as hand-volume.
   * Thumbs up / down = four fingers curled, the thumb pointing up / down with its tip well above /
   * below the index knuckle. A fist (thumb across the fingers) does nothing: a fist exit and a
   * both-fists gestures-off toggle were dropped 2026-12-04.
   * Auto-attached to <a-scene>; window.__xrHandGestures = false before load turns it off.
   */
  AFRAME.registerComponent("xr-hand-gestures", {
    init: function () {
      var sceneEl = this.el;
      try {
        var wx = sceneEl.getAttribute("webxr");
        if (wx && wx.optionalFeatures && wx.optionalFeatures.indexOf("hand-tracking") === -1) {
          wx.optionalFeatures.push("hand-tracking");
          sceneEl.setAttribute("webxr", wx);
        }
      } catch (eFeat) {}
      this._down = { left: 0, right: 0 };
      this._exitFired = false;
      this._ring = null;
      this._onEnter = this.reset.bind(this);
      this._onExit = this.reset.bind(this);
      sceneEl.addEventListener("enter-vr", this._onEnter);
      sceneEl.addEventListener("exit-vr", this._onExit);
      var self = this;
      this._switching = false;
      // Called first for every session selectstart / select / selectend (see guardSessionSelect).
      this._guard = function (e) { return self.onSelectGuard(e); };
      window.__xrHandSwitchGuard = this._guard;
    },
    remove: function () {
      this.el.removeEventListener("enter-vr", this._onEnter);
      this.el.removeEventListener("exit-vr", this._onExit);
      if (window.__xrHandSwitchGuard === this._guard) window.__xrHandSwitchGuard = null;
      this.reset();
    },
    reset: function () {
      this._down.left = 0;
      this._down.right = 0;
      this._thumbs = 0;
      this._power = 0;
      this.clearPinches();
      this._waitOpen = false;
      this._flashUntil = 0;
      this._exitFired = false;
      this._volDir = 0;
      this._volNext = 0;
      this._volShowUntil = 0;
      // No gesture counts until the hand that pinched Enter AR has settled.
      this._armAt = performance.now() + 1500;
      this.showProgress(0);
    },
    // "up" (thumbs up), "down" (thumbs down) or "": the four fingertips near the wrist compared
    // with the hand's own size (wrist → middle-finger knuckle), so it works for small and large
    // hands; the thumb's direction and its tip's height against the index knuckle tell them apart.
    handPose: function (frame, refSpace, hand) {
      var pos = handJointReader(frame, refSpace, hand);
      var wrist = pos("wrist");
      var knuckle = pos("middle-finger-phalanx-proximal");
      if (!wrist || !knuckle) return "";
      var size = jointDist(wrist, knuckle);
      // Untracked hands report every joint at one point (size 0).
      if (size < 0.05 || size > 0.16) return "";
      // A pinch is never a thumbs up / down. Pinching Enter AR with the other fingers curled
      // measured 1.31 (and thumb-index 8 mm).
      var thumb = pos("thumb-tip");
      var indexTip = pos("index-finger-tip");
      if (!thumb || !indexTip || jointDist(thumb, indexTip) < 0.015) return "";
      // Fingertip-to-wrist / hand size, measured on a Quest 3 (2026-11-26): fist 0.85-1.07,
      // relaxed or open 1.5-2.0, pinch with the other fingers out ≈ 1.7 for those fingers.
      // 1.25, not 1.15: a right-hand thumbs down kept the little finger at 1.15-1.21, and the
      // hold kept restarting (2026-12-04). The thumb reach below keeps fists out either way.
      var limit = Number(window.__xrHandCurlRatio) > 0 ? Number(window.__xrHandCurlRatio) : 1.25;
      var tips = ["index-finger-tip", "middle-finger-tip", "ring-finger-tip", "pinky-finger-tip"];
      for (var i = 0; i < tips.length; i++) {
        var tip = pos(tips[i]);
        if (!tip || jointDist(tip, wrist) > size * limit) return "";
      }
      // The thumb must stick out: its tip far from the middle finger's middle joint. A fist lays
      // it against the fingers, and with the palm turned down it points down too, so direction and
      // height alone took two fists for a thumbs down (2026-12-04). Tip to
      // middle-finger-phalanx-intermediate / hand size, measured on a Quest 3 (2026-12-04): fists
      // 0.33-0.49 (palms down or facing), thumbs down 0.65-0.79, thumbs up 0.97-0.99.
      // window.__xrHandThumbReach tunes it (0.6).
      var midJoint = pos("middle-finger-phalanx-intermediate");
      var indexKnuckle = pos("index-finger-phalanx-proximal");
      var thumbBase = pos("thumb-phalanx-proximal");
      if (!midJoint || !indexKnuckle || !thumbBase) return "";
      var reach = jointDist(thumb, midJoint) / size;
      this._lastReach = round2(reach);
      var reachLimit = Number(window.__xrHandThumbReach) > 0 ? Number(window.__xrHandThumbReach) : 0.6;
      if (reach < reachLimit) return "";
      // Height = (thumb tip y - index knuckle y) / hand size, + above / - below; the thumb's
      // direction (proximal joint → tip) must point the same way. Same session: thumbs down
      // -0.57 to -0.64 (direction -0.55 to -0.78), thumbs up +0.65 (direction +0.75).
      // window.__xrHandThumbRatio tunes the height (0.3); hand-exit and hand-pinch-only log it
      // as thumb, and the reach as reach.
      var height = (thumb.y - indexKnuckle.y) / size;
      this._lastThumb = round2(height);
      var thumbLimit = Number(window.__xrHandThumbRatio) > 0 ? Number(window.__xrHandThumbRatio) : 0.3;
      var len = jointDist(thumb, thumbBase);
      if (!(len > 0.01)) return "";
      var dirY = (thumb.y - thumbBase.y) / len;
      if (dirY > 0.5 && height >= thumbLimit) return "up";
      if (dirY < -0.5 && height <= -thumbLimit) return "down";
      return "";
    },
    // +1 (Spider-Man: index and little finger out, middle and ring wrapped), -1 (two fingers: index
    // and middle out, ring and little wrapped) or 0; in both the thumb is folded over the wrapped
    // fingers. Out = tip at least window.__xrHandPointRatio (1.45) hand sizes from the wrist, the
    // little finger window.__xrHandPinkyRatio (1.4: it is shorter). Wrapped = within
    // window.__xrHandVolumeCurlRatio (1.15, tighter than the gun's 1.35: curled fingers measured
    // 0.65-1.0 on a Quest 3, and a relaxed hand's ring / little finger, about 1.2-1.4, no longer
    // passes). A finger between the two limits matches neither. Thumb folded = its tip within
    // window.__xrHandThumbReach (0.6, as in handPose: fists measured 0.33-0.49, a thumb sticking out
    // 0.65+) hand sizes of a wrapped finger's middle joint, so a thumb-out hand ("I love you", a
    // gun, a relaxed hand) does nothing. Any direction. A thumbs up / down curls the index, so it
    // never matches. hand-volume logs the four fingertip distances and the thumb's fold distance.
    volumePose: function (frame, refSpace, hand) {
      var pos = handJointReader(frame, refSpace, hand);
      var wrist = pos("wrist");
      var knuckle = pos("middle-finger-phalanx-proximal");
      if (!wrist || !knuckle) return 0;
      var size = jointDist(wrist, knuckle);
      if (size < 0.05 || size > 0.16) return 0;
      var thumb = pos("thumb-tip");
      var indexTip = pos("index-finger-tip");
      if (!thumb || !indexTip || jointDist(thumb, indexTip) < 0.03) return 0;
      var reach = Number(window.__xrHandPointRatio) > 0 ? Number(window.__xrHandPointRatio) : 1.45;
      var curl = Number(window.__xrHandVolumeCurlRatio) > 0 ? Number(window.__xrHandVolumeCurlRatio) : 1.15;
      var pinkyReach = Number(window.__xrHandPinkyRatio) > 0 ? Number(window.__xrHandPinkyRatio) : 1.4;
      var fingers = ["index-finger", "middle-finger", "ring-finger", "pinky-finger"];
      var out = [];
      var dists = [];
      for (var i = 0; i < fingers.length; i++) {
        var tip = pos(fingers[i] + "-tip");
        if (!tip) return 0;
        var far = jointDist(tip, wrist) / size;
        dists.push(round2(far));
        if (far >= (i === 3 ? pinkyReach : reach)) out.push(true);
        else if (far <= curl) out.push(false);
        else return 0; // half-bent: neither
      }
      var dir = 0;
      if (out[0] && out[1] && !out[2] && !out[3]) dir = -1;
      else if (out[0] && !out[1] && !out[2] && out[3]) dir = 1;
      if (!dir) return 0;
      // The thumb must lie on one of the wrapped fingers.
      var fold = Infinity;
      for (var j = 1; j < fingers.length; j++) {
        if (out[j]) continue;
        var joint = pos(fingers[j] + "-phalanx-intermediate");
        if (joint) fold = Math.min(fold, jointDist(thumb, joint) / size);
      }
      var foldLimit = Number(window.__xrHandThumbReach) > 0 ? Number(window.__xrHandThumbReach) : 0.6;
      if (!(fold < foldLimit)) return 0;
      dists.push(round2(fold));
      this._lastFingers = dists;
      return dir;
    },
    // "gun" = gun shape: index and middle finger out and level, thumb up, ring and little finger curled.
    // "inverted" = the same with the hand rolled over (index side down, thumb pointing down); "" = neither.
    // The two-finger volume-down pose overlaps it, so tick checks the gun first and it wins; a
    // thumbs up / down needs the index curled, so it never overlaps. Out = window.__xrHandPointRatio
    // (1.45 hand sizes from the wrist), level = at most window.__xrHandGunTilt (0.9) along +/-y,
    // thumb up = as in handPose
    // (window.__xrHandThumbRatio), curled = window.__xrHandGunCurlRatio (1.35; looser than the other
    // poses). Measured on a Quest 3 (2026-12-20): index 1.8-1.9, middle 1.9-2.0, ring and little
    // 0.65-1.0, thumb height 0.4-0.6, tilt 0.3-0.81 (0.7 was too tight: holds restarted).
    // Inverted: the hand rolled over, index side down (see roll below), any thumb; not measured yet
    // (2026-12-21). hand-power logs the kind, the four fingers, the thumb height and direction and
    // the roll; hand-volume logs the last gun check's thumb and roll (gun), to tune the inverted gun
    // against volume down.
    gunPose: function (frame, refSpace, hand) {
      var pos = handJointReader(frame, refSpace, hand);
      var wrist = pos("wrist");
      var knuckle = pos("middle-finger-phalanx-proximal");
      if (!wrist || !knuckle) return "";
      var size = jointDist(wrist, knuckle);
      if (size < 0.05 || size > 0.16) return "";
      var thumb = pos("thumb-tip");
      var thumbBase = pos("thumb-phalanx-proximal");
      var indexTip = pos("index-finger-tip");
      var indexBase = pos("index-finger-phalanx-proximal");
      if (!thumb || !thumbBase || !indexTip || !indexBase || jointDist(thumb, indexTip) < 0.03) return "";
      var thumbLen = jointDist(thumb, thumbBase);
      if (!(thumbLen > 0.01)) return "";
      var dirY = (thumb.y - thumbBase.y) / thumbLen;
      var height = (thumb.y - indexBase.y) / size;
      var thumbLimit = Number(window.__xrHandThumbRatio) > 0 ? Number(window.__xrHandThumbRatio) : 0.3;
      // Roll = (little-finger knuckle y - index knuckle y) / hand size: + when the hand is rolled over
      // (index side down), about 0.6 when fully rolled over. The inverted gun is told by the roll alone
      // (window.__xrHandInvertedRoll, 0.4), whatever the thumb does (not pinching): it used to need the
      // thumb pointing well down (the gun's limits mirrored), and a left-hand inverted gun kept its thumb
      // near the curled fingers, missed that and fell through to volume down (2026-12-21). That thumb
      // test also matched a palm-down volume down with the thumb tucked under. A volume-down hand
      // (palm down, up or sideways) keeps the two knuckles about level or the index side up.
      var pinkyBase = pos("pinky-finger-phalanx-proximal");
      var roll = pinkyBase ? (pinkyBase.y - indexBase.y) / size : 0;
      var rollLimit = Number(window.__xrHandInvertedRoll) > 0 ? Number(window.__xrHandInvertedRoll) : 0.4;
      var probe = { dirY: round2(dirY), thumb: round2(height), roll: round2(roll) };
      this._gunProbe = probe;
      var kind = roll >= rollLimit ? "inverted" : dirY > 0.5 && height >= thumbLimit ? "gun" : "";
      if (!kind) return "";
      var reach = Number(window.__xrHandPointRatio) > 0 ? Number(window.__xrHandPointRatio) : 1.45;
      var curl = Number(window.__xrHandGunCurlRatio) > 0 ? Number(window.__xrHandGunCurlRatio) : 1.35;
      var tilt = Number(window.__xrHandGunTilt) > 0 ? Number(window.__xrHandGunTilt) : 0.9;
      var fingers = ["index-finger", "middle-finger", "ring-finger", "pinky-finger"];
      var dists = [];
      for (var i = 0; i < fingers.length; i++) {
        var tip = pos(fingers[i] + "-tip");
        if (!tip) return "";
        var far = jointDist(tip, wrist) / size;
        dists.push(round2(far));
        if (i > 1) {
          if (far > curl) return "";
          continue;
        }
        var base = pos(fingers[i] + "-phalanx-proximal");
        if (!base || far < reach) return "";
        var len = jointDist(tip, base);
        if (!(len > 0.02) || Math.abs(tip.y - base.y) / len > tilt) return "";
      }
      this._lastGun = { kind: kind, fingers: dists, thumb: probe.thumb, dirY: probe.dirY, roll: probe.roll };
      return kind;
    },
    // Current volume 0-1 (0 when muted), from the page's slider, else the <video>.
    readVolume: function () {
      var v = typeof window.__xrVolume === "number" ? window.__xrVolume : NaN;
      if (!isFinite(v)) {
        var slider = document.getElementById("xr-volume");
        v = slider ? parseFloat(slider.value) : NaN;
      }
      if (!isFinite(v)) {
        var video = document.getElementById("chroma-stream");
        if (video) v = video.muted ? 0 : video.volume;
      }
      return isFinite(v) ? Math.max(0, Math.min(1, v)) : 1;
    },
    // Steps the volume by delta through the page, so it saves and shows the new level.
    stepVolume: function (delta) {
      var before = this.readVolume();
      if (typeof window.__xrStepVolume === "function") {
        try { window.__xrStepVolume(delta); } catch (eS) {}
      } else {
        var next = Math.max(0, Math.min(1, Math.round((before + delta) * 10) / 10));
        var slider = document.getElementById("xr-volume");
        if (slider) {
          slider.value = String(next);
          try { slider.dispatchEvent(new Event("input", { bubbles: true })); } catch (eI) {}
        } else {
          var video = document.getElementById("chroma-stream");
          if (video) {
            try { video.volume = next; video.muted = next <= 0; } catch (eV) {}
          }
        }
      }
      var after = this.readVolume();
      try { xrLog("hand-volume", { dir: delta > 0 ? "up" : "down", from: before, to: after, fingers: this._lastFingers, gun: this._gunProbes }); } catch (eL) {}
      return after;
    },
    showVolume: function (v) {
      if (v <= 0) this.showProgress(1, 0xff4040);
      else this.showProgress(v, 0x40c8ff);
    },
    // Spider-Man / two fingers held = volume steps. true while the gesture (or its level display) owns the ring.
    volumeTick: function (dir, now) {
      if (window.__xrHandVolume === false || !dir) {
        this._volDir = 0;
        if (this._volShowUntil && now < this._volShowUntil) return true;
        this._volShowUntil = 0;
        return false;
      }
      var holdMs = Number(window.__xrHandVolumeHoldMs) > 0 ? Number(window.__xrHandVolumeHoldMs) : 400;
      var repeatMs = Number(window.__xrHandVolumeRepeatMs) > 0 ? Number(window.__xrHandVolumeRepeatMs) : 400;
      if (dir !== this._volDir) {
        this._volDir = dir;
        this._volNext = now + holdMs;
      }
      var v = this.readVolume();
      if (now >= this._volNext) {
        v = this.stepVolume(dir * 0.1);
        this._volNext = now + repeatMs;
      }
      this._volShowUntil = now + 800;
      this.showVolume(v);
      return true;
    },
    showProgress: function (p, color) {
      var cam = this.el.camera;
      if (!this._ring) {
        if (!(p > 0) || !cam) return;
        var segs = 48;
        var bg = new THREE.Mesh(
          new THREE.RingGeometry(0.016, 0.022, segs, 1),
          new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.25, depthTest: false })
        );
        var fg = new THREE.Mesh(
          new THREE.RingGeometry(0.016, 0.022, segs, 1, Math.PI / 2, -Math.PI * 2),
          new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, opacity: 0.95, depthTest: false, side: THREE.DoubleSide })
        );
        var group = new THREE.Group();
        group.add(bg);
        group.add(fg);
        group.position.set(0, -0.04, -0.45);
        group.renderOrder = 999;
        bg.renderOrder = 999;
        fg.renderOrder = 1000;
        this._ring = { group: group, fg: fg, segs: segs };
        cam.add(group);
      }
      var on = p > 0;
      this._ring.group.visible = on;
      if (on) {
        var n = Math.max(1, Math.round(this._ring.segs * Math.min(1, p)));
        this._ring.fg.geometry.setDrawRange(0, n * 6);
        this._ring.fg.material.color.setHex(color || 0xffffff);
      }
    },
    // true = keep this select event from the pages. Hand pinches only (a controller trigger goes
    // straight through), and not in pinch-only or with window.__xrHandSwitch = false. Every event
    // of a hand pinch (selectstart, select, selectend) is held; selects are counted until none
    // follows within window.__xrMultiPinchMs (600 ms), then finishPinches decides.
    onSelectGuard: function (e) {
      if (!e || this._replaying) return false;
      if (this._switching) return true;
      if (window.__xrHandSwitch === false || window.__xrHandPinchOnly) return false;
      var src = e.inputSource;
      if (!src || !src.hand) return false;
      var session = (e.frame && e.frame.session) || e.target || null;
      if (this._pinchSession && this._pinchSession !== session) this.clearPinches();
      this._pinchSession = session;
      this._pinchSrc = src;
      if (e.type !== "select") return true;
      this._pinchCount = (this._pinchCount || 0) + 1;
      if (this._pinchTimer) clearTimeout(this._pinchTimer);
      var ms = Number(window.__xrMultiPinchMs) > 0 ? Number(window.__xrMultiPinchMs) : 600;
      this._pinchTimer = setTimeout(this.finishPinches.bind(this), ms);
      return true;
    },
    clearPinches: function () {
      if (this._pinchTimer) clearTimeout(this._pinchTimer);
      this._pinchTimer = 0;
      this._pinchCount = 0;
      this._pinchSession = null;
      this._pinchSrc = null;
    },
    // 1 pinch = handed to the pages now (play / pause, 600 ms late), 2 = Enter AR, 3 = Enter VR
    // (the mode you are already in does nothing), 4 or more = nothing. Same as on the 2D page.
    finishPinches: function () {
      var n = this._pinchCount;
      var session = this._pinchSession;
      var src = this._pinchSrc;
      this.clearPinches();
      if (!session || !xrIsPresenting()) return;
      if (n === 1) {
        // Synthetic copies: the original frame is no longer active, so they carry no frame.
        this._replaying = true;
        try {
          ["selectstart", "select", "selectend"].forEach(function (type) {
            var ev = new Event(type);
            try { ev.inputSource = src; ev.frame = null; } catch (eP) {}
            session.dispatchEvent(ev);
          });
        } catch (eR) {}
        this._replaying = false;
        return;
      }
      var inAr = !!(this.el.is && this.el.is("ar-mode"));
      var toAr = n === 2;
      if (n > 3 || toAr === inAr) {
        try { xrLog("hand-multi-pinch", { n: n, enter: "", ar: inAr }); } catch (eN) {}
        return;
      }
      try { xrLog("hand-multi-pinch", { n: n, enter: toAr ? "ar" : "vr", ar: inAr }); } catch (eL) {}
      this.switchMode(session, toAr);
    },
    // Ends the session and enters the other mode once A-Frame has left it. The last pinch's
    // select is the user activation the new session needs (Chromium keeps it ~5 s); the wait
    // (window.__xrHandSwitchDelayMs, 1000 ms) lets the old session's teardown (exit-vr settles
    // after 900 ms) finish first.
    switchMode: function (session, toAr) {
      if (this._switching) return;
      var sceneEl = this.el;
      var self = this;
      this._switching = true;
      this.showProgress(0);
      try { xrLog("hand-switch", { to: toAr ? "ar" : "vr" }); } catch (eL) {}
      var d = Number(window.__xrHandSwitchDelayMs);
      var delay = window.__xrHandSwitchDelayMs != null && isFinite(d) && d >= 0 ? d : 1000;
      var done = false;
      function fail(err) {
        try { xrLog("hand-switch-failed", { to: toAr ? "ar" : "vr", error: String(err) }); } catch (eF) {}
      }
      function enter() {
        self._switching = false;
        if (xrIsPresenting()) return;
        try {
          var p = toAr ? (sceneEl.enterAR ? sceneEl.enterAR() : sceneEl.enterVR(true)) : sceneEl.enterVR();
          if (p && p.catch) p.catch(fail);
        } catch (eEnter) { fail(eEnter); }
      }
      function onExit() {
        if (done) return;
        done = true;
        clearTimeout(giveUp);
        sceneEl.removeEventListener("exit-vr", onExit);
        setTimeout(enter, delay);
      }
      var giveUp = setTimeout(function () {
        if (done) return;
        done = true;
        sceneEl.removeEventListener("exit-vr", onExit);
        self._switching = false;
        fail("exit-vr never came");
      }, 4000);
      sceneEl.addEventListener("exit-vr", onExit);
      try {
        if (sceneEl.exitVR) sceneEl.exitVR();
        else if (session) session.end();
      } catch (eEnd) {
        try { if (session) session.end(); } catch (eEnd2) {}
      }
    },
    // Asks the PC to close our pages and, for kind "gun", turn the proximity sensor on and Wi-Fi off;
    // "inverted" closes the pages only. The kind is left in window.__xrPowerKind for the watcher.
    // false = no watcher is reading this page, nothing asked.
    // Date.now(), not performance.now(): the watcher drops a request older than 10 s by it, so one
    // left while adb was away cannot close the pages later.
    requestPower: function (kind) {
      var seen = Number(window.__xrPowerSeen) || 0;
      var heard = seen > 0 && Date.now() - seen < 20000;
      if (heard) {
        window.__xrPowerKind = kind === "inverted" ? "inverted" : "gun";
        window.__xrPowerRequest = Date.now();
      }
      var g = this._lastGun || {};
      try { xrLog("hand-power", { kind: kind, sent: heard, fingers: g.fingers, thumb: g.thumb, dirY: g.dirY, roll: g.roll }); } catch (eL) {}
      return heard;
    },
    tick: function () {
      var sceneEl = this.el;
      if (window.__xrHandGestures === false) return;
      var frame = sceneEl.frame;
      var xr = sceneEl.renderer && sceneEl.renderer.xr;
      if (!frame || !xr || !xr.isPresenting) return;
      var session = frame.session;
      var refSpace = xr.getReferenceSpace && xr.getReferenceSpace();
      if (!session || !refSpace || !frame.getJointPose) return;
      var holdMs = Number(window.__xrHandExitHoldMs) > 0 ? Number(window.__xrHandExitHoldMs) : 1000;
      var now = performance.now();
      if (this._armAt && now < this._armAt) {
        this._down.left = 0;
        this._down.right = 0;
        return;
      }
      var down = { left: false, right: false };
      var thumbs = { left: false, right: false };
      var best = 0;
      var point = 0;
      var gun = "";
      var sources = session.inputSources || [];
      for (var i = 0; i < sources.length; i++) {
        var src = sources[i];
        if (!src || !src.hand || (src.handedness !== "left" && src.handedness !== "right")) continue;
        var pose = "";
        try { pose = this.handPose(frame, refSpace, src.hand); } catch (eJ) {}
        down[src.handedness] = pose === "down";
        thumbs[src.handedness] = pose === "up";
        if (!pose) {
          // Gun first: it is two fingers out too, so it must not count as volume down.
          var gunKind = "";
          this._gunProbe = null;
          try { gunKind = this.gunPose(frame, refSpace, src.hand); } catch (eT) {}
          if (!this._gunProbes) this._gunProbes = {};
          this._gunProbes[src.handedness] = this._gunProbe;
          if (gunKind) {
            // A gun on one hand and an inverted gun on the other = neither.
            gun = gun && gun !== gunKind ? "both" : gunKind;
          } else {
            var pt = 0;
            try { pt = this.volumePose(frame, refSpace, src.hand); } catch (eP) {}
            // One hand two fingers, the other Spider-Man = no volume change.
            if (pt) point = point && point !== pt ? 2 : pt;
          }
        }
        if (pose !== "down") continue;
        if (!this._down[src.handedness]) this._down[src.handedness] = now;
        best = Math.max(best, (now - this._down[src.handedness]) / holdMs);
      }
      if (!down.left) this._down.left = 0;
      if (!down.right) this._down.right = 0;
      if (this._exitFired || this._switching) return;
      // Amber / green flash after a toggle, then the ring hides.
      if (this._flashUntil) {
        if (now < this._flashUntil) return;
        this._flashUntil = 0;
        this.showProgress(0);
      }
      // After a toggle or a power press, nothing counts until the hands have left the pose.
      if (this._waitOpen) {
        if (down.left || down.right || thumbs.left || thumbs.right || gun) return;
        this._waitOpen = false;
      }
      if (gun === "both") gun = "";
      // Both thumbs up = pinch-only on / off (pinches play / pause, a thumbs down does not exit).
      if (thumbs.left && thumbs.right) {
        if (!this._thumbs) this._thumbs = now;
        var pThumbs = (now - this._thumbs) / holdMs;
        if (pThumbs < 1) {
          this.showProgress(pThumbs, 0xffb000);
          return;
        }
        this._thumbs = 0;
        this._waitOpen = true;
        window.__xrHandPinchOnly = !window.__xrHandPinchOnly;
        this._flashUntil = now + 700;
        this.showProgress(1, window.__xrHandPinchOnly ? 0xffb000 : 0x40ff60);
        try { xrLog("hand-pinch-only", { on: !!window.__xrHandPinchOnly, thumb: this._lastThumb, reach: this._lastReach }); } catch (eP) {}
        return;
      }
      this._thumbs = 0;
      // Gun shape = proximity sensor on + Wi-Fi off; inverted gun = close tabs only. Not while a
      // thumbs down is filling the exit ring. A pose lost for under 200 ms (a tracking flicker)
      // does not restart the hold; switching between gun and inverted does.
      if (gun) this._powerLast = now;
      else if (this._power && now - this._powerLast < 200) gun = this._powerKind;
      if (gun && !(best > 0) && !window.__xrHandPinchOnly && window.__xrHandPower !== false) {
        this._volDir = 0;
        this._volShowUntil = 0;
        if (gun !== this._powerKind) this._power = 0;
        this._powerKind = gun;
        if (!this._power) this._power = now;
        var powerColor = gun === "inverted" ? 0x4060ff : 0xc060ff;
        var powerMs = Number(window.__xrHandPowerHoldMs) > 0 ? Number(window.__xrHandPowerHoldMs) : 2000;
        var pPower = (now - this._power) / powerMs;
        if (pPower < 1) {
          this.showProgress(pPower, powerColor);
          return;
        }
        this._power = 0;
        this._waitOpen = true;
        this._flashUntil = now + 700;
        this.showProgress(1, this.requestPower(gun) ? powerColor : 0xff4040);
        return;
      }
      this._power = 0;
      this._powerKind = "";
      if (window.__xrHandPinchOnly) {
        this._volDir = 0;
        this._volShowUntil = 0;
        this.showProgress(0);
        return;
      }
      // Spider-Man / two fingers = volume up / down, unless a thumbs down is filling the exit ring.
      if (best > 0) {
        this._volDir = 0;
        this._volShowUntil = 0;
      } else if (this.volumeTick(point === 2 ? 0 : point, now)) {
        return;
      }
      this.showProgress(best);
      if (best >= 1) {
        this._exitFired = true;
        this.showProgress(0);
        try { xrLog("hand-exit", { ar: !!(sceneEl.is && sceneEl.is("ar-mode")), thumb: this._lastThumb, reach: this._lastReach }); } catch (eL) {}
        try {
          if (sceneEl.exitVR) sceneEl.exitVR();
          else session.end();
        } catch (eEnd) {
          try { session.end(); } catch (eEnd2) {}
        }
      }
    }
  });

  // Every immersive session asks for hand-tracking, offers included. A-Frame offers a VR session
  // (navigator.xr.offerSession, Quest Browser's own Enter VR) while <a-scene> starts, before
  // xr-hand-gestures can add the feature, and offers again only after a VR session, not after AR:
  // VR entered after AR used that page-load offer and got no hands (seen 2026-11-26). This script
  // runs from <head>, before the scene, so the wrapper is in place for the first offer.
  // The same wrapper puts the hand-switch guard on each new session before A-Frame or the pages
  // see it, so its listeners run first and can keep the switch pinch from them.
  function guardSessionSelect(session) {
    if (!session || session.__xrSwitchGuard || !session.addEventListener) return session;
    session.__xrSwitchGuard = true;
    ["selectstart", "select", "selectend"].forEach(function (type) {
      session.addEventListener(type, function (e) {
        var g = window.__xrHandSwitchGuard;
        var keep = false;
        try { keep = !!(g && g(e)); } catch (eG) {}
        if (keep) e.stopImmediatePropagation();
      });
    });
    return session;
  }
  (function requestHandTrackingAlways() {
    var xr = navigator.xr;
    if (!xr || xr.__xrHandFeature) return;
    xr.__xrHandFeature = true;
    ["requestSession", "offerSession"].forEach(function (name) {
      var orig = xr[name];
      if (typeof orig !== "function") return;
      xr[name] = function (mode, opts) {
        if (window.__xrHandGestures !== false && typeof mode === "string" && mode.indexOf("immersive-") === 0) {
          var o = {};
          for (var k in (opts || {})) o[k] = opts[k];
          var req = o.requiredFeatures || [];
          var opt = (o.optionalFeatures || []).slice();
          if (req.indexOf("hand-tracking") === -1 && opt.indexOf("hand-tracking") === -1) opt.push("hand-tracking");
          o.optionalFeatures = opt;
          opts = o;
        }
        var p = orig.call(xr, mode, opts);
        if (typeof mode === "string" && mode.indexOf("immersive-") === 0 && p && typeof p.then === "function") {
          p = p.then(guardSessionSelect);
        }
        return p;
      };
    });
  })();

  // On the 2D page (not in VR / AR): pinch twice = Enter AR, three times = Enter VR. A hand pinch
  // is a click there; the page gets no hand joints outside a session, and a session can only start
  // from a click, so this counts clicks on the page itself. Each click is held back from the pages
  // (stopped at window, capture phase) until no other follows within __xrMultiPinchMs (600 ms): one
  // click is then passed on to the page (play / pause, 600 ms late), 2 or 3 enter AR / VR without
  // touching play / pause, more do nothing. The session starts well inside the ~5 s a click allows.
  // Not on page controls (buttons, inputs, the picker overlay, transport bar, archive list), in
  // fullscreen, or with window.__xrMultiPinch = false. Logged as multi-pinch {n}.
  (function multiPinchEnter() {
    var skip = "#xr-transport, #xr-reopen, #overlay, #xr-archive-float, #xr-archive-dd,"
      + " .a-enter-vr, .a-enter-ar, .a-dialog, .a-modal, button, input, select, textarea, a, label,"
      + " [role=button], [contenteditable]";
    var count = 0;
    var timer = 0;
    var target = null;
    var replaying = false;
    function scene() { return document.querySelector("a-scene"); }
    function presenting(s) {
      try { return !!(s && s.renderer && s.renderer.xr && s.renderer.xr.isPresenting); } catch (e) { return false; }
    }
    function finish() {
      timer = 0;
      var n = count;
      var t = target;
      count = 0;
      target = null;
      if (n === 1) {
        // A single pinch: hand it to the pages now (play / pause).
        replaying = true;
        try { (t && t.isConnected && t.click ? t : document.body).click(); } catch (eC) {}
        replaying = false;
        return;
      }
      if (n > 3) { try { xrLog("multi-pinch", { n: n, enter: "" }); } catch (eN) {} return; }
      var s = scene();
      if (!s || presenting(s)) return;
      var ar = n === 2;
      try { xrLog("multi-pinch", { n: n, enter: ar ? "ar" : "vr" }); } catch (eL) {}
      try {
        var p = ar ? (s.enterAR ? s.enterAR() : s.enterVR(true)) : s.enterVR();
        if (p && p.catch) p.catch(function (err) { try { xrLog("multi-pinch-failed", { error: String(err) }); } catch (eF) {} });
      } catch (eEnter) {
        try { xrLog("multi-pinch-failed", { error: String(eEnter) }); } catch (eF2) {}
      }
    }
    window.addEventListener("click", function (e) {
      if (replaying || window.__xrMultiPinch === false || !e.isTrusted) return;
      var t = e.target;
      if (t && t.closest && t.closest(skip)) return;
      if (document.fullscreenElement) return;
      if (presenting(scene())) return;
      e.stopImmediatePropagation();
      count += 1;
      target = t;
      if (timer) clearTimeout(timer);
      var ms = Number(window.__xrMultiPinchMs) > 0 ? Number(window.__xrMultiPinchMs) : 600;
      timer = setTimeout(finish, ms);
    }, true);
  })();

  // Voice in VR / AR: "torch", "screen on", "screen off" (the Quest control page's voice commands; that page is
  // hidden meanwhile, and its parse() is this one, looser). A page cannot reach the PC for that, so it leaves
  // window.__xrVoiceCmd and __xrVoiceRequest for quest_tools' Watch-QuestXrLock.ps1, as the gun shape does,
  // which answers with window.__xrVoiceDone(ok). The ring flashes white (heard), then green (done) or red (not
  // done, or no PC listening). The 2D page listens too, on the headset while it is the page in use, and shows a
  // line of text instead of the ring. Only with the microphone allowed for this page before: a question in
  // VR / AR would end the session, so the 2D page shows a button for it once.
  // window.__xrVoice = false turns it off. Logged as voice {cmd, sent} (never what was said) and voice-error.
  (function xrVoice() {
    var Rec = window.SpeechRecognition || window.webkitSpeechRecognition;
    var GAP = 100;
    var on = false, rec = null, timer = 0, wait = GAP, lastCmd = "", lastAt = 0, button = null, blocked = false, note = null, noteTimer = 0;

    // Stricter than on the control page: a video's own speech reaches the microphone too.
    function parse(t) {
      var w = String(t).toLowerCase().replace(/flash light/g, "flashlight").replace(/[^a-z' ]/g, " ").split(/\s+/).filter(Boolean);
      function has() { for (var i = 0; i < arguments.length; i++) if (w.indexOf(arguments[i]) !== -1) return true; return false; }
      if (!w.length || w.length > 4 || has("don't", "not", "no", "never")) return "";
      var near = w.length <= 2;
      var off = has("off") || (near && has("of"));
      if (has("torch", "flashlight") || (near && has("porch", "torque"))) return off ? "" : "torch";
      if (has("screen", "lamp", "light", "lights") || (near && has("scream"))) return off ? "off" : has("on") ? "on" : "";
      return "";
    }
    window.__xrVoiceParse = parse;

    function flash(color) {
      var s = document.querySelector("a-scene");
      var g = s && s.components && s.components["xr-hand-gestures"];
      if (!g || !on) return;
      g._flashUntil = performance.now() + 700;
      g.showProgress(1, color);
    }
    // The 2D page's answer; hidden again after ms, then next().
    function say(text, ms, next) {
      if (!note) {
        note = document.createElement("div");
        note.id = "xr-voice-note";
        note.style.cssText = "position:fixed;top:.75rem;left:50%;transform:translateX(-50%);z-index:10071;padding:.6rem 1rem;"
          + "border-radius:999px;background:#0f172a;color:#f8fafc;font:600 1rem system-ui,sans-serif;pointer-events:none";
      }
      // Fullscreen shows only what is inside that element.
      (document.fullscreenElement || document.body).appendChild(note);
      note.textContent = text;
      note.hidden = false;
      clearTimeout(noteTimer);
      noteTimer = setTimeout(function () { if (next) next(); else note.hidden = true; }, ms);
    }
    function label(cmd) { return cmd === "torch" ? "Torch" : "Screen " + cmd; }
    window.__xrVoiceDone = function (ok, why) {
      if (presenting(document.querySelector("a-scene"))) flash(ok ? 0x40ff60 : 0xff4040);
      else say(label(lastCmd) + (ok ? ": done" : ": not done" + (why ? " - " + why : "")), ok ? 2500 : 6000);
    };

    function heard(cmd) {
      var now = Date.now();
      if (cmd === lastCmd && now - lastAt < 3000) return;
      lastCmd = cmd;
      lastAt = now;
      // The PC looks at a 2D page less often: up to 10 s until the first answer, so there it is always asked.
      if (!presenting(document.querySelector("a-scene"))) {
        window.__xrVoiceCmd = cmd;
        window.__xrVoiceRequest = now;
        try { xrLog("voice", { cmd: cmd, page: "2d" }); } catch (eL2) {}
        say(label(cmd) + "...", 20000, function () { say(label(cmd) + ": no answer from the PC", 4000); });
        return;
      }
      var seen = Number(window.__xrVoiceSeen) || 0;
      var sent = seen > 0 && now - seen < 20000;
      if (sent) {
        window.__xrVoiceCmd = cmd;
        window.__xrVoiceRequest = now;
      }
      try { xrLog("voice", { cmd: cmd, sent: sent }); } catch (eL) {}
      flash(sent ? 0xffffff : 0xff4040);
    }

    function listen() {
      clearTimeout(timer);
      if (!on || rec) return;
      var r = rec = new Rec();
      var began = Date.now();
      var acted = -1;
      r.lang = "en-US";
      r.continuous = true;
      r.interimResults = true;
      r.maxAlternatives = 8;
      r.onresult = function (e) {
        if (rec !== r) return;
        for (var i = e.resultIndex; i < e.results.length; i++) {
          if (i === acted) continue;
          for (var j = 0; j < e.results[i].length; j++) {
            var cmd = parse(e.results[i][j].transcript);
            if (cmd) { acted = i; heard(cmd); break; }
          }
        }
      };
      r.onerror = function (e) {
        if (rec !== r || e.error === "no-speech" || e.error === "aborted") return;
        try { xrLog("voice-error", { error: e.error }); } catch (eL) {}
        if (e.error === "not-allowed" || e.error === "service-not-allowed") { blocked = true; stop(); }
      };
      // The browser ends it by itself every few seconds.
      r.onend = function () {
        if (rec !== r) return;
        rec = null;
        wait = Date.now() - began > 1000 ? GAP : Math.min(wait * 2, 15000);
        timer = setTimeout(listen, wait);
      };
      try { r.start(); } catch (eS) {
        try { xrLog("voice-error", { error: String(eS) }); } catch (eL2) {}
        blocked = true;
        stop();
      }
    }
    function stop() {
      on = false;
      clearTimeout(timer);
      var r = rec;
      rec = null;
      if (r) { try { r.abort(); } catch (eA) {} }
    }
    function micState() {
      try {
        return navigator.permissions.query({ name: "microphone" }).then(function (p) { return p.state; }, function () { return ""; });
      } catch (eP) { return Promise.resolve(""); }
    }
    function presenting(scene) { return !!(scene.is && (scene.is("vr-mode") || scene.is("ar-mode"))); }

    // The 2D page listens on the headset only, and only while it is the page in use.
    function inUse() {
      return /OculusBrowser|Quest/i.test(navigator.userAgent) && document.visibilityState === "visible" && document.hasFocus();
    }
    function update() {
      var scene = document.querySelector("a-scene");
      function wanted() { return window.__xrVoice !== false && !blocked && (presenting(scene) || inUse()); }
      if (!wanted()) { stop(); return; }
      if (on) return;
      micState().then(function (state) {
        if (on || !wanted()) return;
        if (presenting(scene)) { try { xrLog("voice-start", { mic: state }); } catch (eL) {} }
        if (state !== "granted") return;
        on = true;
        wait = GAP;
        listen();
      });
    }

    function attach() {
      var scene = document.querySelector("a-scene");
      if (!scene || !Rec || !window.isSecureContext || window.__xrVoice === false) return;
      scene.addEventListener("enter-vr", function () {
        if (button) button.hidden = true;
        blocked = false;
        update();
      });
      scene.addEventListener("exit-vr", function () {
        if (button) button.hidden = false;
        update();
      });
      window.addEventListener("focus", update);
      window.addEventListener("blur", update);
      document.addEventListener("visibilitychange", update);
      update();
      micState().then(function (state) {
        if (state !== "prompt" || !navigator.mediaDevices || !/OculusBrowser|Quest/i.test(navigator.userAgent)) return;
        button = document.createElement("button");
        button.type = "button";
        button.id = "xr-voice-allow";
        button.textContent = "Allow voice";
        button.style.cssText = "position:fixed;top:.5rem;right:.75rem;z-index:10070;padding:.6rem .9rem;border-radius:999px;"
          + "border:1px solid #444;background:#1e293b;color:#f8fafc;font:600 .95rem system-ui,sans-serif;cursor:pointer";
        button.hidden = presenting(scene);
        button.addEventListener("click", function () {
          navigator.mediaDevices.getUserMedia({ audio: true }).then(function (s) {
            s.getTracks().forEach(function (t) { t.stop(); });
            button.remove();
            button = null;
            blocked = false;
            update();
          }, function (err) { button.textContent = "Microphone not allowed"; try { xrLog("voice-error", { error: String(err) }); } catch (eL) {} });
        });
        document.body.appendChild(button);
      });
    }
    if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", attach);
    else attach();
  })();

  function attachHandGestures() {
    if (window.__xrHandGestures === false) return;
    var scene = document.querySelector("a-scene");
    if (scene && !scene.hasAttribute("xr-hand-gestures")) scene.setAttribute("xr-hand-gestures", "");
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", attachHandGestures);
  else attachHandGestures();
})();
