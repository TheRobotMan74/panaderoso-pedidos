// Arma las fotos de la ficha de la App Store (1320 x 2868) a partir de las capturas que toma
// .github/workflows/capturas-iphone.yml. Uso: node tienda/iphone/armar-fotos.js CARPETA_CON_CAPTURAS
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

const FOTOS = [
  ['panes', 'Pan recién horneado', 'Escoge tus favoritos en segundos'],
  ['pedido', 'Tú escoges el día', 'Y te lo llevamos hasta tu puerta'],
  ['mapa', 'Sigue tu pedido en vivo', 'Mira en el mapa cuánto le falta'],
  ['detalle', 'Hojaldre de verdad', 'Crujiente por fuera, suavecito por dentro'],
  ['menu', 'Junta y te regalamos', 'Con tu tarjeta de lealtad'],
  ['chat', 'Platica con el panadero', 'Te contestamos en el chat de la app'],
  ['casa', 'Marca tu casa', 'Y guarda hasta 3 direcciones'],
];

const raiz = path.join(__dirname, '..', '..');
const datos = (ruta, tipo) => `data:${tipo};base64,${fs.readFileSync(ruta).toString('base64')}`;
const letra = (n) => datos(path.join(raiz, 'assets', 'fonts', n), 'font/ttf');

(async () => {
  const origen = process.argv[2];
  const destino = path.join(__dirname, 'fotos', 'es-MX');
  for (const vieja of fs.readdirSync(destino)) fs.unlinkSync(path.join(destino, vieja));
  const navegador = await chromium.launch();
  const hoja = await navegador.newPage({ viewport: { width: 1320, height: 2868 }, deviceScaleFactor: 1 });
  for (const [i, [nombre, titulo, texto]] of FOTOS.entries()) {
    const ext = fs.existsSync(path.join(origen, `${nombre}.png`)) ? 'png' : 'jpg';
    const captura = datos(path.join(origen, `${nombre}.${ext}`), ext === 'png' ? 'image/png' : 'image/jpeg');
    await hoja.setContent(`<!doctype html><style>
      @font-face { font-family: F; src: url(${letra('Fraunces-Bold.ttf')}); }
      @font-face { font-family: N; src: url(${letra('Nunito-Bold.ttf')}); }
      * { box-sizing: border-box; margin: 0; }
      body { width: 1320px; height: 2868px; overflow: hidden; text-align: center;
        background: linear-gradient(172deg, #FFE2A0 0%, #F6C445 52%, #E8960F 100%); }
      h1 { font: 118px/1.1 F; letter-spacing: -2px; color: #3B2A1A; padding-top: 150px; white-space: nowrap; }
      p { font: 58px/1.3 N; color: #5E3A10; margin-top: 22px; }
      .cel { position: relative; width: 1064px; height: 2270px; margin: 92px auto 0; padding: 26px;
        border-radius: 176px; background: #2B1D12; box-shadow: 0 40px 110px rgba(90, 50, 0, .42); }
      .cel img { width: 1012px; height: 2199px; border-radius: 150px; display: block; }
      .isla { position: absolute; top: 58px; left: 50%; width: 290px; height: 84px; margin-left: -145px;
        border-radius: 42px; background: #120C07; }
    </style><h1>${titulo}</h1><p>${texto}</p>
    <div class="cel"><img src="${captura}"><div class="isla"></div></div>`);
    await hoja.evaluate(() => document.fonts.ready);
    const ancho = await hoja.evaluate(() => document.querySelector('h1').scrollWidth);
    if (ancho > 1320) throw new Error(`"${titulo}" no cabe`);
    await hoja.screenshot({ path: path.join(destino, `${i + 1}-${nombre}.jpg`), type: 'jpeg', quality: 92 });
  }
  await navegador.close();
})();
