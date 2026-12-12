// Correos bonitos (recuperar la contraseña y confirmar el correo), con el oso y los colores de la app.
// Va en tablas y con estilos dentro de cada etiqueta porque así lo entienden
// Gmail, Outlook y las apps de correo del celular.

const C = {
  crema: '#FBF4E6',
  papel: '#FFFCF6',
  miel: '#F4B41A',
  mielClara: '#FFE3A3',
  caramelo: '#A85F06',
  tostado: '#7A4A12',
  cacao: '#3B2A1E',
  canela: '#7A6352',
  borde: '#F0E0C2',
};

const SERIF = "Georgia, 'Times New Roman', serif";
const SANS = "'Nunito', 'Segoe UI', Roboto, Helvetica, Arial, sans-serif";

function escapar(s) {
  return String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

/**
 * Arma un correo con el oso arriba, un título, un párrafo, un botón grande y una nota.
 * Todos los textos van ya escritos; aquí solo se escapan.
 */
function armarCorreo({ nombre = '', subject, previa, titulo, parrafo, boton, debajoDelBoton, notaTitulo, nota,
  enlace, logo = 'cid:oso' }) {
  const saludo = nombre ? `¡Hola, ${escapar(nombre)}!` : '¡Hola!';
  const url = escapar(enlace);

  return `<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light">
<meta name="supported-color-schemes" content="light">
<title>${escapar(subject)}</title>
</head>
<body style="margin:0; padding:0; background:${C.crema};">
<div style="display:none; max-height:0; overflow:hidden; opacity:0; color:transparent;">${escapar(previa)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="${C.crema}" style="background:${C.crema};">
  <tr>
    <td align="center" style="padding:28px 14px 36px;">
      <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:520px;">

        <!-- Encabezado de miel con el oso -->
        <tr>
          <td align="center" bgcolor="${C.miel}" style="background:${C.miel}; background-image:linear-gradient(135deg,#F7C547,#E8960F); border-radius:28px 28px 0 0; padding:30px 24px 26px;">
            <img src="${escapar(logo)}" width="104" height="104" alt="Panaderoso" style="display:block; width:104px; height:104px; border-radius:50%; border:5px solid ${C.papel}; background:${C.papel};">
            <div style="font-family:${SERIF}; font-size:22px; font-weight:bold; color:${C.cacao}; padding-top:12px; letter-spacing:0.3px;">Panaderoso</div>
            <div style="font-family:${SANS}; font-size:13px; font-weight:bold; color:#5A3A12; padding-top:2px;">Pan recién horneado a tu puerta</div>
          </td>
        </tr>

        <!-- Tarjeta -->
        <tr>
          <td bgcolor="${C.papel}" style="background:${C.papel}; border:1px solid ${C.borde}; border-top:0; border-radius:0 0 28px 28px; padding:30px 28px 26px;">
            <div style="font-family:${SANS}; font-size:16px; font-weight:bold; color:${C.canela};">${saludo} 👋</div>
            <h1 style="margin:6px 0 0; font-family:${SERIF}; font-size:28px; line-height:1.2; color:${C.cacao}; font-weight:bold;">${escapar(titulo)}</h1>
            <p style="margin:12px 0 0; font-family:${SANS}; font-size:16px; line-height:1.55; color:${C.canela};">
              ${escapar(parrafo)}
            </p>

            <!-- Botón -->
            <table role="presentation" cellpadding="0" cellspacing="0" border="0" align="center" style="margin:26px auto 10px;">
              <tr>
                <td align="center" bgcolor="${C.caramelo}" style="border-radius:18px; background:${C.caramelo}; background-image:linear-gradient(135deg,#C27512,#8E4E05);">
                  <a href="${url}" target="_blank" style="display:inline-block; padding:17px 34px; font-family:${SANS}; font-size:17px; font-weight:bold; color:#FFFFFF; text-decoration:none; border-radius:18px;">${escapar(boton).replace(' ', '&nbsp; ')}</a>
                </td>
              </tr>
            </table>
            <div style="text-align:center; font-family:${SANS}; font-size:13px; color:${C.canela};">${escapar(debajoDelBoton)}</div>

            <!-- Línea punteada, como en el ticket de la app -->
            <div style="border-top:2px dashed #E2CFAF; margin:26px 0 18px; height:0; line-height:0; font-size:0;">&nbsp;</div>

            <p style="margin:0; font-family:${SANS}; font-size:14px; line-height:1.5; color:${C.canela};">
              <strong style="color:${C.cacao};">${escapar(notaTitulo)}</strong> ${escapar(nota)}
            </p>
            <p style="margin:14px 0 0; font-family:${SANS}; font-size:12.5px; line-height:1.5; color:${C.canela};">
              ¿El botón no abre? Copia y pega este enlace en tu navegador:<br>
              <a href="${url}" target="_blank" style="color:${C.caramelo}; word-break:break-all;">${url}</a>
            </p>
          </td>
        </tr>

        <tr>
          <td align="center" style="padding:20px 10px 0; font-family:${SANS}; font-size:12.5px; line-height:1.5; color:${C.canela};">
            🥐 Con cariño, el equipo de Panaderoso
          </td>
        </tr>
      </table>
    </td>
  </tr>
</table>
</body>
</html>`;
}

/**
 * Arma el correo de "olvidé mi contraseña".
 * @param {{nombre?: string, enlace: string, logo?: string}} datos
 *   nombre: primer nombre del cliente (puede ir vacío).
 *   enlace: enlace de Firebase para poner la contraseña nueva.
 *   logo: de dónde sale la imagen del oso (en el correo real va adjunta como "cid:oso").
 */
function correoRecuperacion({ nombre = '', enlace, logo = 'cid:oso' }) {
  const subject = 'Cambia tu contraseña de Panaderoso 🥐';
  const html = armarCorreo({
    nombre,
    subject,
    previa: 'Toca el botón para crear una contraseña nueva. El enlace sirve por 1 hora.',
    titulo: '¿Olvidaste tu contraseña?',
    parrafo: 'No pasa nada. Toca el botón para crear una contraseña nueva y seguir pidiendo tu pan calientito.',
    boton: '🔑 Crear contraseña nueva',
    debajoDelBoton: 'El enlace sirve durante 1 hora.',
    notaTitulo: '¿No lo pediste tú?',
    nota: 'Ignora este correo: tu contraseña sigue igual.',
    enlace,
    logo,
  });

  const text = [
    nombre ? `¡Hola, ${nombre}!` : '¡Hola!',
    '',
    '¿Olvidaste tu contraseña? No pasa nada.',
    'Abre este enlace para crear una contraseña nueva (sirve durante 1 hora):',
    enlace,
    '',
    'Si tú no lo pediste, ignora este correo: tu contraseña sigue igual.',
    '',
    'Con cariño, el equipo de Panaderoso 🥐',
  ].join('\n');

  return { subject, html, text };
}

/**
 * Arma el correo para confirmar el correo de una cuenta nueva.
 * @param {{nombre?: string, enlace: string, logo?: string}} datos
 *   enlace: enlace de Firebase que marca el correo como confirmado.
 */
function correoVerificacion({ nombre = '', enlace, logo = 'cid:oso' }) {
  const subject = 'Confirma tu correo para pedir en Panaderoso 🥐';
  const html = armarCorreo({
    nombre,
    subject,
    previa: 'Toca el botón y regresa a la app: ya podrás hacer tu pedido.',
    titulo: 'Confirma tu correo',
    parrafo: 'Gracias por crear tu cuenta. Toca el botón para confirmar que este correo es tuyo; '
      + 'luego regresa a la app de Panaderoso y ya podrás pedir tu pan calientito.',
    boton: '✅ Confirmar mi correo',
    debajoDelBoton: 'Si el enlace ya no sirve, pide otro desde la app.',
    notaTitulo: '¿No creaste una cuenta?',
    nota: 'Ignora este correo y no pasa nada.',
    enlace,
    logo,
  });

  const text = [
    nombre ? `¡Hola, ${nombre}!` : '¡Hola!',
    '',
    'Gracias por crear tu cuenta en Panaderoso.',
    'Abre este enlace para confirmar tu correo y luego regresa a la app:',
    enlace,
    '',
    'Si tú no creaste una cuenta, ignora este correo.',
    '',
    'Con cariño, el equipo de Panaderoso 🥐',
  ].join('\n');

  return { subject, html, text };
}

module.exports = { correoRecuperacion, correoVerificacion };
