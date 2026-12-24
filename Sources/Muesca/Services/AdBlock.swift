import Foundation
import WebKit

/// Bloqueo de anuncios del mini reproductor. Mismo truco que Brave Shields/uBlock
/// usan para YouTube (sus anuncios salen de los mismos servidores que el vídeo, así
/// que bloquear dominios no sirve):
///
/// 1. **Datos del reproductor**: un script en el mundo de la página, antes de que
///    cargue YouTube, borra `adPlacements`, `playerAds`, `adSlots`… de la respuesta
///    del reproductor (`ytInitialPlayerResponse`, `JSON.parse`, `Response.json`). El
///    reproductor cree que el vídeo no tiene anuncios.
/// 2. **Plan B**: si aun así se cuela uno (`#movie_player.ad-showing`), se silencia,
///    se salta al final, se acelera y se pulsa "Saltar"; al acabar se restaura. También
///    quita el aviso "los bloqueadores infringen…" si aparece.
///
/// **No hay reglas de red ni de CSS (`WKContentRuleList`)**, a propósito: con
/// cualquier lista de reglas (bloquear doubleclick/googlesyndication/imasdk/
/// `/pagead/`/`ad_break`, o solo ocultar `.video-ads`/`.ytp-ad-module`) el vídeo
/// tardaba >12 s en arrancar; solo con el script, ~5-7 s y sin anuncios. Medido el
/// 2026-12-16 con el mismo vídeo, en frío y en caliente. Sin bloqueo, ese vídeo
/// metía 2 anuncios seguidos.
///
/// YouTube cambia esto a menudo: si vuelven los anuncios, revisar `KEYS` y los
/// selectores. Contadores en `window.__muescaAB` (`muesca://mini-status` →
/// `mini-status.json`, campo `ads`: `pruned` = respuestas limpiadas, `skipped` =
/// anuncios que se colaron y se saltaron).
enum AdBlock {
    /// Quita listas de reglas que pudieran quedar de versiones anteriores y sigue.
    /// No se usa `WKContentRuleList` a propósito (ver la nota de arriba).
    static func apply(enabled: Bool, to ucc: WKUserContentController, then: @escaping () -> Void) {
        ucc.removeAllContentRuleLists()
        then()
    }

    /// Capas 3 y 4. Va en el mundo de la página (por defecto) y al inicio del documento.
    static let script = WKUserScript(source: """
    (function(){
      if (!/(^|\\.)youtube\\.com$/.test(location.hostname) || window.__muescaAB) return;
      var S = window.__muescaAB = {pruned:0, skipped:0, inAd:false};
      var KEYS = ['adPlacements','adSlots','playerAds','adBreakHeartbeatParams','adBreakParams'];
      function prune(o, d){
        if (!o || typeof o !== 'object' || d > 3) return o;
        if (Array.isArray(o)) { for (var i=0;i<o.length && i<20;i++) prune(o[i], d+1); return o; }
        var hit = false;
        for (var k=0;k<KEYS.length;k++) if (KEYS[k] in o) { try { delete o[KEYS[k]]; } catch(e){} hit = true; }
        if (hit) S.pruned++;
        if (o.playerResponse) prune(o.playerResponse, d+1);
        if (o.response && typeof o.response === 'object') prune(o.response, d+1);
        return o;
      }
      var jp = JSON.parse;
      JSON.parse = function(){ var r = jp.apply(this, arguments); try { prune(r, 0); } catch(e){} return r; };
      if (window.Response && Response.prototype.json) {
        var rj = Response.prototype.json;
        Response.prototype.json = function(){ return rj.apply(this, arguments).then(function(r){ try { prune(r, 0); } catch(e){} return r; }); };
      }
      var ipr;
      try { Object.defineProperty(window, 'ytInitialPlayerResponse', {configurable:true,
            get: function(){ return ipr; }, set: function(v){ ipr = prune(v, 0); }}); } catch(e){}

      // Plan B: si se cuela un anuncio, se silencia, se salta y se pulsa "Saltar".
      setInterval(function(){
        var p = document.getElementById('movie_player');
        var v = document.querySelector('video.html5-main-video') || document.querySelector('video');
        if (!p || !v) return;
        var ad = p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting');
        if (ad) {
          if (!S.inAd) { S.inAd = true; S.wasMuted = v.muted; S.skipped++; }
          v.muted = true;
          try { if (isFinite(v.duration) && v.duration > 0) v.currentTime = Math.max(0, v.duration - 0.1); } catch(e){}
          try { v.playbackRate = 16; } catch(e){}
          document.querySelectorAll('.ytp-skip-ad-button,.ytp-ad-skip-button,.ytp-ad-skip-button-modern,.ytp-ad-skip-button-container button')
            .forEach(function(b){ try { b.click(); } catch(e){} });
        } else if (S.inAd) {
          S.inAd = false; v.muted = !!S.wasMuted; try { v.playbackRate = 1; } catch(e){}
        }
        // Aviso "los bloqueadores de anuncios infringen…": se quita y se reanuda.
        var enf = document.querySelector('ytd-enforcement-message-view-model');
        if (enf) {
          var dlg = enf.closest('tp-yt-paper-dialog'); (dlg || enf).remove();
          document.querySelectorAll('tp-yt-iron-overlay-backdrop').forEach(function(b){ b.remove(); });
          if (v.paused) v.play().catch(function(){});
        }
      }, 300);
    })();
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
}
