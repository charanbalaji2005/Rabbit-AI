// Browser page shown on 127.0.0.1 after `rabbit login` hands back to the terminal.
// The mascot is the same soft 3D "clay" bunny as the app, drawn as inline SVG (no assets,
// no network): it cheers with confetti on success, and looks worried with drooping ears on errors.

const bunny = (good) => `
<svg class="bunny ${good ? "good" : "bad"}" viewBox="0 0 200 200" width="180" height="180" role="img" aria-label="${good ? "Rabbit AI bunny cheering" : "Rabbit AI bunny looking worried"}">
  <defs>
    <radialGradient id="clay" cx="35%" cy="30%" r="78%">
      <stop offset="0" stop-color="#ffffff"/><stop offset=".55" stop-color="#f1ecff"/><stop offset="1" stop-color="#cbbff2"/>
    </radialGradient>
    <linearGradient id="earIn" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#f58aae"/><stop offset="1" stop-color="#ffc2d4"/></linearGradient>
    <radialGradient id="blush"><stop offset="0" stop-color="#f58aae" stop-opacity=".75"/><stop offset="1" stop-color="#f58aae" stop-opacity="0"/></radialGradient>
    <radialGradient id="halo"><stop offset="0" stop-color="${good ? "#8b5cf6" : "#ef4444"}" stop-opacity=".35"/><stop offset=".6" stop-color="${good ? "#2dd4bf" : "#ef4444"}" stop-opacity=".12"/><stop offset="1" stop-color="#000" stop-opacity="0"/></radialGradient>
    <radialGradient id="shadow"><stop offset="0" stop-color="#000" stop-opacity=".45"/><stop offset="1" stop-color="#000" stop-opacity="0"/></radialGradient>
    <linearGradient id="arm" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#fff"/><stop offset="1" stop-color="#d9cff6"/></linearGradient>
    <clipPath id="mouthClip"><path d="${good ? "M90 113 Q100 112 110 113 Q110 127 100 127.8 Q90 127 90 113Z" : "M93 121 Q100 115 107 121 Q100 119 93 121Z"}"/></clipPath>
  </defs>
  <circle cx="100" cy="104" r="96" fill="url(#halo)"/>
  <ellipse class="shadow" cx="100" cy="192" rx="42" ry="5.5" fill="url(#shadow)"/>
  <g class="body">
    <circle cx="133" cy="166" r="9" fill="url(#clay)"/>
    <ellipse cx="84" cy="185" rx="13" ry="6.5" fill="url(#clay)"/><ellipse cx="84" cy="187" rx="5" ry="2.2" fill="#f58aae"/>
    <ellipse cx="116" cy="185" rx="13" ry="6.5" fill="url(#clay)"/><ellipse cx="116" cy="187" rx="5" ry="2.2" fill="#f58aae"/>
    <ellipse cx="100" cy="155" rx="36" ry="32" fill="url(#clay)"/>
    <ellipse cx="100" cy="160" rx="20" ry="19" fill="#fff" opacity=".9"/>
    <g class="ear ear-l"><ellipse cx="80" cy="40" rx="14" ry="36" fill="url(#clay)"/><ellipse cx="80" cy="42" rx="7" ry="27" fill="url(#earIn)"/></g>
    <g class="ear ear-r"><ellipse cx="120" cy="40" rx="14" ry="36" fill="url(#clay)"/><ellipse cx="120" cy="42" rx="7" ry="27" fill="url(#earIn)"/></g>
    <ellipse cx="100" cy="100" rx="50" ry="44" fill="url(#clay)"/>
    ${good
      ? `<path d="M72.5 101 Q81 91 89.5 101 M110.5 101 Q119 91 127.5 101" fill="none" stroke="#2a2438" stroke-width="3.4" stroke-linecap="round"/>`
      : `<path d="M72 89 L87 93 M128 89 L113 93" stroke="#2a2438" stroke-width="2.6" stroke-linecap="round"/>
         <ellipse class="eye" cx="81" cy="100" rx="4" ry="5.2" fill="#2a2438"/><ellipse class="eye" cx="119" cy="100" rx="4" ry="5.2" fill="#2a2438"/>`}
    <ellipse cx="72" cy="110" rx="9" ry="5" fill="url(#blush)"/><ellipse cx="128" cy="110" rx="9" ry="5" fill="url(#blush)"/>
    <ellipse cx="100" cy="107" rx="3" ry="2" fill="#f58aae"/>
    ${good
      ? `<path class="mouth" d="M90 113 Q100 112 110 113 Q110 127 100 127.8 Q90 127 90 113Z" fill="#2a2438"/>
         <g clip-path="url(#mouthClip)"><ellipse cx="100" cy="126" rx="6.5" ry="4.2" fill="#f58aae"/></g>`
      : `<path d="M93 121 Q100 114 107 121" fill="none" stroke="#2a2438" stroke-width="3" stroke-linecap="round"/>`}
    ${good
      ? `<g class="arm arm-l"><line x1="79" y1="140" x2="61" y2="117" stroke="url(#arm)" stroke-width="17" stroke-linecap="round"/><circle cx="61" cy="117" r="9.6" fill="url(#clay)"/></g>
         <g class="arm arm-r"><line x1="121" y1="140" x2="139" y2="117" stroke="url(#arm)" stroke-width="17" stroke-linecap="round"/><circle cx="139" cy="117" r="9.6" fill="url(#clay)"/></g>`
      : `<g><line x1="78" y1="142" x2="84" y2="160" stroke="url(#arm)" stroke-width="17" stroke-linecap="round"/><circle cx="84" cy="160" r="9.6" fill="url(#clay)"/></g>
         <g><line x1="122" y1="142" x2="116" y2="160" stroke="url(#arm)" stroke-width="17" stroke-linecap="round"/><circle cx="116" cy="160" r="9.6" fill="url(#clay)"/></g>`}
  </g>
  ${good ? `
  <path class="spark s1" d="M34 70 Q35.5 78.5 44 80 Q35.5 81.5 34 90 Q32.5 81.5 24 80 Q32.5 78.5 34 70Z" fill="#f5f5f4"/>
  <path class="spark s2" d="M168 44 Q169 49 174 50 Q169 51 168 56 Q167 51 162 50 Q167 49 168 44Z" fill="#a855f7"/>
  <path class="spark s3" d="M164 128 Q165 133 170 134 Q165 135 164 140 Q163 135 158 134 Q163 133 164 128Z" fill="#6366f1"/>` : ""}
</svg>`;

const confetti = () => {
  const colors = ["#a855f7", "#6366f1", "#2dd4bf", "#f472b6", "#facc15"];
  let dots = "";
  for (let i = 0; i < 18; i++) {
    const a = (i / 18) * Math.PI * 2;
    const d = 90 + (i % 3) * 22;
    dots += `<i style="--x:${Math.round(Math.cos(a) * d)}px;--y:${Math.round(Math.sin(a) * d - 30)}px;--c:${colors[i % colors.length]};--d:${(i % 4) * 40}ms"></i>`;
  }
  return `<div class="confetti" aria-hidden="true">${dots}</div>`;
};

export const PAGE = (title, body, good) => `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Rabbit AI CLI</title>
<style>
body{font-family:system-ui,-apple-system,"Segoe UI",sans-serif;background:radial-gradient(ellipse at 50% 0%,#1b1730,#0a0a0b 60%);color:#f5f5f4;display:grid;place-items:center;min-height:100vh;margin:0;text-align:center}
main{position:relative;max-width:420px;padding:28px 32px 36px;border-radius:28px;background:linear-gradient(180deg,#18171d,#121214);border:1px solid #2a2a2e;box-shadow:0 30px 80px -30px #000}
.stage{position:relative;height:180px;margin:-4px auto 8px;width:180px}
h1{font-size:22px;margin:0 0 10px}p{color:#a8a29e;margin:0;line-height:1.5}code{color:#2dd4bf}
.bunny{display:block;overflow:visible;animation:pop .7s cubic-bezier(.2,1.5,.4,1) both}
.bunny .body{animation:bob 2.4s ease-in-out .7s infinite;transform-box:view-box;transform-origin:100px 190px}
.bunny .shadow{animation:shadow 2.4s ease-in-out .7s infinite;transform-box:view-box;transform-origin:100px 192px}
.ear{transform-box:view-box}
.good .ear-l{transform-origin:80px 74px;animation:earL 2.4s ease-in-out infinite}
.good .ear-r{transform-origin:120px 74px;animation:earR 2.4s ease-in-out infinite}
.bad .ear-l{transform-origin:80px 74px;transform:rotate(-34deg)}
.bad .ear-r{transform-origin:120px 74px;transform:rotate(34deg)}
.arm{transform-box:view-box}
.arm-l{transform-origin:79px 140px;animation:waveL 1.2s ease-in-out infinite}
.arm-r{transform-origin:121px 140px;animation:waveR 1.2s ease-in-out infinite}
.spark{transform-box:fill-box;transform-origin:center;animation:twinkle 1.8s ease-in-out infinite}
.s2{animation-delay:.6s}.s3{animation-delay:1.2s}
.bad .eye{animation:blink 3.2s infinite;transform-box:fill-box;transform-origin:center}
.confetti{position:absolute;left:50%;top:50%;width:0;height:0}
.confetti i{position:absolute;width:8px;height:8px;border-radius:50%;background:var(--c);opacity:0;animation:burst 1.1s cubic-bezier(.15,.8,.3,1) calc(.35s + var(--d)) forwards}
@keyframes pop{from{transform:scale(.3) translateY(30px);opacity:0}to{transform:none;opacity:1}}
@keyframes bob{0%,100%{transform:translateY(0) scale(1,1)}50%{transform:translateY(-7px) scale(.98,1.02)}}
@keyframes shadow{0%,100%{transform:scale(1);opacity:1}50%{transform:scale(.82);opacity:.7}}
@keyframes earL{0%,100%{transform:rotate(-12deg)}50%{transform:rotate(-19deg)}}
@keyframes earR{0%,100%{transform:rotate(12deg)}50%{transform:rotate(20deg)}}
@keyframes waveL{0%,100%{transform:rotate(0)}50%{transform:rotate(-14deg)}}
@keyframes waveR{0%,100%{transform:rotate(0)}50%{transform:rotate(14deg)}}
@keyframes twinkle{0%,100%{transform:scale(.4);opacity:.4}50%{transform:scale(1.1);opacity:1}}
@keyframes blink{0%,92%,100%{transform:scaleY(1)}95%{transform:scaleY(.1)}}
@keyframes burst{0%{transform:translate(0,0) scale(.4);opacity:1}70%{opacity:1}100%{transform:translate(var(--x),var(--y)) scale(1);opacity:0}}
@media (prefers-reduced-motion:reduce){*,*::before,*::after{animation:none!important}.confetti{display:none}}
</style></head>
<body><main><div class="stage">${bunny(good)}${good ? confetti() : ""}</div><h1>${title}</h1><p>${body}</p></main></body></html>`;
