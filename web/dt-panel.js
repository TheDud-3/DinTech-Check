/* DinTech-Check - panel de resultado (Paso 5). Lo inyecta el servidor local en cada página de prueba.
   No acepta nada de la página: solo manda al programa el resultado que el técnico elige. */
(function () {
  'use strict';
  var DT = window.DT;
  if (!DT || !DT.base) { return; }                       // abierta como archivo (modo consola): sin panel
  var preguntas = Array.isArray(DT.preguntas) ? DT.preguntas : (DT.preguntas ? [DT.preguntas] : []);
  var permisos = Array.isArray(DT.permisos) ? DT.permisos : (DT.permisos ? [DT.permisos] : []);
  var respuestas = {};                                   // id -> { estado, nota }
  var dispositivo = window.DT_DISPOSITIVO || DT.dispositivoInicial || '';
  var terminado = false;
  var abierto = (DT.panelInicial !== 'cerrado');
  var estadosPerm = {};

  var ETQ = { funciona: 'Funciona', falla: 'Falla', no_probado: 'No probado' };

  function post(ruta, cuerpo, fin) {
    var txt = JSON.stringify(cuerpo);
    try {
      return fetch(DT.base + ruta, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: txt, credentials: 'omit' })
        .then(function (r) { return r.ok; })
        .catch(function () { return false; });
    } catch (e) { return Promise.resolve(false); }
  }

  var host = document.createElement('div');
  host.id = 'dt-panel-host';
  var inline = document.getElementById('dt-inline');
  if (inline) { host.style.cssText = 'display:block;width:100%'; inline.appendChild(host); }
  else { host.style.cssText = 'position:fixed;right:12px;bottom:12px;z-index:2147483647;max-width:min(420px,calc(100vw - 24px))'; document.body.appendChild(host); }
  var root = host.attachShadow ? host.attachShadow({ mode: 'open' }) : host;

  var css = document.createElement('style');
  css.textContent =
    ':host{all:initial}*{box-sizing:border-box}' +
    '.p{font:14px/1.4 "Segoe UI",Arial,sans-serif;color:#1b1f24;background:#fff;border:2px solid #0b5cad;border-radius:12px;box-shadow:0 6px 24px rgba(0,0,0,.35);overflow:hidden}' +
    '.h{display:flex;align-items:center;justify-content:space-between;gap:8px;background:#0b5cad;color:#fff;padding:8px 12px;font-weight:600;cursor:default}' +
    '.h button{background:transparent;border:0;color:#fff;font-size:16px;cursor:pointer;padding:0 4px}' +
    '.b{padding:10px 12px;max-height:70vh;overflow:auto}' +
    '.q{border-top:1px solid #d0d7de;padding:8px 0}.q:first-child{border-top:0;padding-top:0}' +
    '.n{font-weight:600}.t{color:#44505c;margin:2px 0 6px}' +
    '.r{display:flex;gap:6px;flex-wrap:wrap}' +
    '.r button{flex:1 1 auto;min-width:96px;padding:8px 10px;border-radius:8px;border:2px solid #8c959f;background:#f6f8fa;font:inherit;font-weight:600;cursor:pointer;color:#1b1f24}' +
    '.r button.ok.sel{background:#1a7f37;border-color:#1a7f37;color:#fff}' +
    '.r button.fa.sel{background:#cf222e;border-color:#cf222e;color:#fff}' +
    '.r button.np.sel{background:#6e7781;border-color:#6e7781;color:#fff}' +
    'textarea{width:100%;margin-top:6px;min-height:44px;resize:vertical;font:inherit;border:1px solid #8c959f;border-radius:6px;padding:6px}' +
    '.s{font-size:12px;color:#44505c;margin-top:2px}.s.e{color:#cf222e;font-weight:600}' +
    '.a{display:flex;gap:6px;flex-wrap:wrap;border-top:1px solid #d0d7de;margin-top:8px;padding-top:8px}' +
    '.a button{flex:1 1 auto;padding:8px 10px;border-radius:8px;border:2px solid #0b5cad;background:#fff;color:#0b5cad;font:inherit;font-weight:600;cursor:pointer}' +
    '.a button.pri{background:#0b5cad;color:#fff}' +
    '.perm{font-size:12px;color:#1b1f24;background:#f6f8fa;border:1px solid #d0d7de;border-radius:8px;padding:6px 8px;margin-top:8px}' +
    '.perm b.bad{color:#cf222e}details{margin-top:4px}summary{cursor:pointer;color:#0b5cad}' +
    '.fin{background:#dafbe1;border:1px solid #1a7f37;border-radius:8px;padding:6px 8px;margin-top:8px;font-weight:600}';
  root.appendChild(css);

  var wrap = document.createElement('div');
  wrap.className = 'p';
  root.appendChild(wrap);

  // Los botones no toman el foco: así Enter/Espacio del teclado nunca "aprietan" un resultado por error
  function boton(txt, clase, fn) {
    var b = document.createElement('button');
    b.type = 'button';
    b.tabIndex = -1;
    b.className = clase || '';
    b.textContent = txt;
    b.addEventListener('mousedown', function (e) { e.preventDefault(); });
    b.addEventListener('click', function (e) { if (e.detail === 0) { return; } fn(e); });   // detail 0 = activado con el teclado
    return b;
  }

  function visible(q) { return !q.dispositivo || q.dispositivo === dispositivo; }

  function enviar(q) {
    var r = respuestas[q.id];
    if (!r || !r.estado) { return Promise.resolve(false); }
    r.msg = 'Enviando…'; r.err = false; dibujar();
    var cuerpo = { prueba: q.id, estado: r.estado, nota: r.nota || '' };
    // la página puede armar un resumen propio (teclas no probadas, zonas del touchpad…): así no lo escribe el técnico
    try { if (typeof window.DT_RESUMEN === 'function') { var d = window.DT_RESUMEN(q.id); if (d) { cuerpo.detalle = String(d).slice(0, 900); } } } catch (e) { }
    return post('resultado', cuerpo).then(function (ok) {
      r.msg = ok ? 'Enviado al programa ✔' : 'No se pudo enviar: contestá en la ventana del programa (tecla C).';
      r.err = !ok; dibujar();
      return ok;
    });
  }

  function elegir(q, estado) {
    var r = respuestas[q.id] || (respuestas[q.id] = { estado: '', nota: '' });
    r.estado = estado;
    enviar(q);
    if (DT.capturaAuto && estado !== 'no_probado') { guardarCaptura(true); }
  }

  var finEnviado = false;
  function terminar() {
    if (terminado) { return; }
    terminado = true; dibujar();
    var p = Promise.resolve();
    // se reenvía el resultado con el resumen final (por si se siguió probando después de elegir) y se guarda la captura
    preguntas.filter(visible).forEach(function (q) { if (respuestas[q.id] && respuestas[q.id].estado) { p = p.then(function () { return enviar(q); }); } });
    if (DT.capturaAuto) { p = p.then(function () { return guardarCaptura(true); }); }
    p.then(function () {
      if (finEnviado) { return true; }
      finEnviado = true; return post('fin', { pagina: DT.pagina });
    }).then(function () { dibujar(); });
  }

  // ---- Captura de imagen (evidencia) ------------------------------------------------------------------
  // Orden: 1) hook de la página, 2) cuadro de video en vivo (cámara), 3) "foto" de la propia página (teclado, etc.),
  // 4) captura de pantalla del navegador (pide permiso) si la foto de la página no se pudo.
  function aPng(cv) { return cv.toDataURL('image/png'); }

  function fotoDePagina() {
    return new Promise(function (resolve, reject) {
      try {
        var de = document.documentElement;
        var w = Math.max(de.scrollWidth, window.innerWidth), h = Math.max(de.scrollHeight, window.innerHeight);
        // se recorta al contenido real (sin el blanco de abajo) para que se lea mejor en la miniatura del reporte
        var fondo = Math.ceil(document.body.getBoundingClientRect().bottom + (window.pageYOffset || 0)) + 24;
        if (fondo >= 240 && fondo < h) { h = fondo; }
        var clon = de.cloneNode(true);
        // el fondo de la página se aplica al <html> del clon para que cubra toda la imagen
        function transp(c) { return !c || c === 'transparent' || /rgba\(\s*0,\s*0,\s*0,\s*0\s*\)/.test(c); }
        var bgH = getComputedStyle(de).backgroundColor, bgB = getComputedStyle(document.body).backgroundColor;
        var bg = !transp(bgH) ? bgH : (!transp(bgB) ? bgB : '#ffffff');
        clon.style.background = bg; clon.style.minHeight = h + 'px';
        var p = clon.querySelector('#dt-panel-host'); if (p && p.parentNode) { p.parentNode.removeChild(p); }
        var sc = clon.querySelectorAll('script'); for (var i = 0; i < sc.length; i++) { sc[i].parentNode.removeChild(sc[i]); }
        // lo que vive en propiedades y no en atributos (canvas, casillas, textos) se pasa al clon
        var oc = de.querySelectorAll('canvas'), cc = clon.querySelectorAll('canvas');
        for (var k = 0; k < oc.length && k < cc.length; k++) {
          try { var im = document.createElement('img'); im.src = aPng(oc[k]); im.setAttribute('style', 'width:' + oc[k].clientWidth + 'px;height:' + oc[k].clientHeight + 'px'); cc[k].parentNode.replaceChild(im, cc[k]); } catch (e1) { }
        }
        var oi = de.querySelectorAll('input'), ci = clon.querySelectorAll('input');
        for (var m = 0; m < oi.length && m < ci.length; m++) {
          if (oi[m].checked) { ci[m].setAttribute('checked', 'checked'); } else { ci[m].removeAttribute('checked'); }
          ci[m].setAttribute('value', oi[m].value);
        }
        clon.setAttribute('xmlns', 'http://www.w3.org/1999/xhtml');
        var xml = new XMLSerializer().serializeToString(clon);
        var esc = Math.min(1, 1600 / w);
        var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="' + w + '" height="' + h + '"><foreignObject x="0" y="0" width="100%" height="100%">' + xml + '</foreignObject></svg>';
        var img = new Image();
        img.onload = function () {
          try {
            var cv = document.createElement('canvas');
            cv.width = Math.max(1, Math.round(w * esc)); cv.height = Math.max(1, Math.round(h * esc));
            var g = cv.getContext('2d'); g.fillStyle = bg; g.fillRect(0, 0, cv.width, cv.height);
            g.drawImage(img, 0, 0, cv.width, cv.height);
            resolve(aPng(cv));
          } catch (e2) { reject(e2); }
        };
        img.onerror = function () { reject(new Error('no se pudo dibujar la página')); };
        img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
      } catch (e) { reject(e); }
    });
  }

  function capturaPantalla() {
    if (!navigator.mediaDevices || !navigator.mediaDevices.getDisplayMedia) { return Promise.reject(new Error('el navegador no permite capturar la pantalla')); }
    return navigator.mediaDevices.getDisplayMedia({ video: true, preferCurrentTab: true }).then(function (st) {
      var v = document.createElement('video'); v.muted = true; v.srcObject = st;
      return v.play().then(function () { return new Promise(function (ok) { setTimeout(ok, 500); }); }).then(function () {
        var cv = document.createElement('canvas'); cv.width = v.videoWidth; cv.height = v.videoHeight;
        cv.getContext('2d').drawImage(v, 0, 0);
        var u = aPng(cv); st.getTracks().forEach(function (t) { t.stop(); }); return u;
      });
    });
  }

  function obtenerImagen(id) {
    try { if (typeof window.DT_CAPTURA === 'function') { var u = window.DT_CAPTURA(id); if (u) { return Promise.resolve(u); } } } catch (e) { }
    var v = document.querySelector('video');
    if (v && v.videoWidth > 0) {
      var esc = Math.min(1, 1280 / v.videoWidth);
      var cv = document.createElement('canvas'); cv.width = Math.round(v.videoWidth * esc); cv.height = Math.round(v.videoHeight * esc);
      try { cv.getContext('2d').drawImage(v, 0, 0, cv.width, cv.height); return Promise.resolve(aPng(cv)); } catch (e2) { }
    }
    return fotoDePagina().catch(function () { return capturaPantalla(); });
  }

  var avisoCaptura = '';
  function guardarCaptura(auto) {
    var vis = preguntas.filter(visible);
    if (!vis.length) { return Promise.resolve(false); }
    avisoCaptura = auto ? 'Guardando captura…' : 'Capturando…'; dibujar();
    return obtenerImagen(vis[0].id).then(function (uri) {
      var b64 = String(uri).replace(/^data:image\/png;base64,/, '');
      return post('captura', { prueba: vis[0].id, png: b64 });
    }).then(function (ok) {
      avisoCaptura = ok ? 'Captura guardada en el reporte ✔' : 'No se pudo guardar la captura (¿imagen muy grande?).';
      dibujar();
    }).catch(function (e) {
      avisoCaptura = 'No se pudo capturar: ' + (e && e.message ? e.message : e); dibujar();
    });
  }
  function capturar() { guardarCaptura(false); }

  function permisosHtml() {
    if (!permisos.length) { return null; }
    var d = document.createElement('div');
    d.className = 'perm';
    var NOM = { camera: 'Cámara', microphone: 'Micrófono' };
    var EST = { granted: 'permitido', denied: 'BLOQUEADO', prompt: 'pregunta al usarla' };
    var linea = document.createElement('div');
    linea.appendChild(document.createTextNode('Contexto seguro (127.0.0.1): ' + (window.isSecureContext ? 'sí' : 'NO') + '. '));
    permisos.forEach(function (p) {
      var s = estadosPerm[p] || 'consultando…';
      var b = document.createElement('b');
      if (s === 'denied') { b.className = 'bad'; }
      b.textContent = (NOM[p] || p) + ': ' + (EST[s] || s) + '. ';
      linea.appendChild(b);
    });
    d.appendChild(linea);
    var det = document.createElement('details');
    var sm = document.createElement('summary'); sm.textContent = 'Cómo verificar o arreglar los permisos';
    det.appendChild(sm);
    var ul = document.createElement('div');
    ul.innerHTML = '1) Clic en el candado (o el ícono de ajustes) a la izquierda de la dirección → Cámara / Micrófono → <b>Permitir</b>, y recargá la página.<br>' +
      '2) Si dice BLOQUEADO: en Chrome/Edge abrí <b>chrome://settings/content/camera</b> (o <b>edge://settings/content/camera</b>) y sacá <b>http://127.0.0.1</b> de «No permitido».<br>' +
      '3) En Windows: Configuración → Privacidad y seguridad → Cámara / Micrófono → activá el acceso y <b>«Permitir que las aplicaciones de escritorio accedan»</b>.<br>' +
      '4) Si el equipo tiene un interruptor o tecla Fn de cámara/micrófono, comprobá que esté activado.';
    det.appendChild(ul);
    d.appendChild(det);
    return d;
  }

  function consultarPermisos() {
    if (!navigator.permissions || !navigator.permissions.query) { permisos.forEach(function (p) { estadosPerm[p] = 'no se puede consultar'; }); return; }
    permisos.forEach(function (p) {
      try {
        navigator.permissions.query({ name: p }).then(function (r) {
          estadosPerm[p] = r.state; dibujar();
          r.onchange = function () { estadosPerm[p] = r.state; dibujar(); };
        }).catch(function () { estadosPerm[p] = 'no se puede consultar'; dibujar(); });
      } catch (e) { estadosPerm[p] = 'no se puede consultar'; }
    });
  }

  function dibujar() {
    while (wrap.firstChild) { wrap.removeChild(wrap.firstChild); }
    var h = document.createElement('div'); h.className = 'h';
    var tt = document.createElement('span'); tt.textContent = 'DinTech-Check · ' + (DT.grupo || 'Resultado de la prueba');
    h.appendChild(tt);
    var tg = boton(abierto ? '—' : '+', '', function () { abierto = !abierto; dibujar(); });
    tg.title = abierto ? 'Minimizar' : 'Abrir';
    h.appendChild(tg);
    wrap.appendChild(h);
    if (!abierto) { return; }

    var b = document.createElement('div'); b.className = 'b';
    var vis = preguntas.filter(visible);
    var faltan = 0;
    vis.forEach(function (q) {
      var r = respuestas[q.id] || { estado: '', nota: '' };
      if (!r.estado && !q.opcional) { faltan++; }
      var bl = document.createElement('div'); bl.className = 'q';
      var n = document.createElement('div'); n.className = 'n'; n.textContent = q.nombre; bl.appendChild(n);
      var t = document.createElement('div'); t.className = 't'; t.textContent = q.texto || ''; bl.appendChild(t);
      var fila = document.createElement('div'); fila.className = 'r';
      [['funciona', 'ok', 'Funciona ✔'], ['falla', 'fa', 'Falla ✖'], ['no_probado', 'np', 'No probado']].forEach(function (x) {
        fila.appendChild(boton(x[2], x[1] + (r.estado === x[0] ? ' sel' : ''), function () { elegir(q, x[0]); }));
      });
      bl.appendChild(fila);
      var ta = document.createElement('textarea');
      ta.placeholder = 'Nota (opcional): qué viste, en qué falla…';
      ta.value = r.nota || '';
      ['keydown', 'keyup', 'keypress'].forEach(function (ev) { ta.addEventListener(ev, function (e) { e.stopPropagation(); }); });
      ta.addEventListener('input', function () { (respuestas[q.id] || (respuestas[q.id] = { estado: '', nota: '' })).nota = ta.value; });
      ta.addEventListener('change', function () { if (respuestas[q.id] && respuestas[q.id].estado) { enviar(q); } });
      bl.appendChild(ta);
      if (r.msg) { var s = document.createElement('div'); s.className = 's' + (r.err ? ' e' : ''); s.textContent = r.msg; bl.appendChild(s); }
      b.appendChild(bl);
    });

    var pm = permisosHtml();
    if (pm) { b.appendChild(pm); }

    var ac = document.createElement('div'); ac.className = 'a';
    if (DT.captura) { ac.appendChild(boton('Guardar captura', '', capturar)); }
    ac.appendChild(boton(terminado ? 'Terminado ✔' : 'Terminar y seguir', 'pri', terminar));
    b.appendChild(ac);
    if (avisoCaptura) { var sc = document.createElement('div'); sc.className = 's'; sc.textContent = avisoCaptura; b.appendChild(sc); }

    var f = document.createElement('div');
    if (terminado) { f.className = 'fin'; f.textContent = 'Listo: ya podés cerrar esta pestaña, el programa sigue con la próxima prueba.'; }
    else if (!faltan && vis.length) { f.className = 'fin'; f.textContent = 'Resultado enviado. Cuando termines de probar apretá «Terminar y seguir» o cerrá la pestaña.'; }
    else { f.className = 's'; f.textContent = 'Si cerrás la pestaña sin responder, lo que falte queda como «No probado».'; }
    b.appendChild(f);
    wrap.appendChild(b);
  }

  window.addEventListener('dt-dispositivo', function (e) { dispositivo = (e && e.detail) || ''; dibujar(); });
  document.addEventListener('fullscreenchange', function () { host.style.display = document.fullscreenElement ? 'none' : 'block'; });
  window.addEventListener('pagehide', function () {
    if (finEnviado) { return; }
    finEnviado = true; terminado = true;
    try { navigator.sendBeacon(DT.base + 'fin', new Blob([JSON.stringify({ pagina: DT.pagina })], { type: 'application/json' })); } catch (e) { }
  });

  consultarPermisos();
  dibujar();
})();
