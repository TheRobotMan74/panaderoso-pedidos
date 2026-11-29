#!/usr/bin/env node
// Regresa a su fecha los pedidos YA ENTREGADOS (o cancelados) que se fueron
// con un día al usar "Mover día" (antes del arreglo de moverDia, se movían
// todos los pedidos, hasta los entregados). Se corre en Cloud Shell:
//
//   node scripts/regresar-entregados.js 2026-11-29
//
// La fecha es la de ANTES de mover (la que dice "Movido del …").
// Qué hace (se puede correr otra vez sin problema):
//   1. Muestra los días de entrega que hay de hoy en adelante.
//   2. Busca los pedidos movidos desde esa fecha. Los entregados y cancelados
//      vuelven a su fecha y hora de antes, sin el "Movido del …". Los pendientes
//      no se tocan (esos sí van en el día nuevo).
// Necesita `npm install --prefix functions` (usa el firebase-admin de ahí).
const path = require('node:path');

module.paths.unshift(path.join(__dirname, '..', 'functions', 'node_modules'));
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue, FieldPath } = require('firebase-admin/firestore');

const PENDIENTES = ['recibido', 'confirmado', 'enCamino'];
const DIA_RE = /^\d{4}-\d{2}-\d{2}$/;

async function main() {
  const desde = process.argv[2];
  if (!DIA_RE.test(String(desde))) {
    console.error('Uso: node scripts/regresar-entregados.js AAAA-MM-DD   (la fecha de antes de mover)');
    process.exit(1);
  }
  initializeApp({ projectId: process.env.GOOGLE_CLOUD_PROJECT || 'panaderoso' });
  const db = getFirestore();

  const hoy = new Date(Date.now() - 6 * 3600 * 1000).toISOString().slice(0, 10); // hora de México
  const dias = await db.collection('deliveryDays').where(FieldPath.documentId(), '>=', hoy).get();
  console.log(`\nDías de entrega de hoy (${hoy}) en adelante: ${dias.size}`);
  for (const d of dias.docs) {
    const slots = d.get('slots') || [];
    console.log(`  ${d.id}  ${d.get('open') ? 'abierto' : 'pausado'}${d.get('closed') ? ', repartiendo' : ''}`
      + `  horarios: ${slots.join(', ') || '-'}`);
  }

  const movidos = await db.collection('orders').where('movedFrom.date', '==', desde).get();
  console.log(`\nPedidos que se movieron desde el ${desde}: ${movidos.size}`);
  let regresados = 0;
  for (const o of movidos.docs) {
    const mf = o.get('movedFrom') || {};
    const quien = o.get('customerName') || o.id;
    const estado = o.get('status');
    if (PENDIENTES.includes(estado)) {
      console.log(`  = ${quien}: ${estado}, se queda en ${o.get('deliveryDate')} ${o.get('slot')}`);
      continue;
    }
    console.log(`  ← ${quien}: ${estado}, de ${o.get('deliveryDate')} ${o.get('slot')} `
      + `regresa a ${mf.date} ${mf.slot || o.get('slot')}`);
    await o.ref.update({
      deliveryDate: mf.date,
      slot: mf.slot || o.get('slot'),
      slotMinutes: Number(mf.slotMinutes) || Number(o.get('slotMinutes')) || 60,
      movedFrom: FieldValue.delete(),
      movedAt: FieldValue.delete(),
    });
    regresados++;
  }
  console.log(`\nListo: ${regresados} ${regresados === 1 ? 'pedido regresó' : 'pedidos regresaron'} a su fecha.\n`);
}

main().catch((e) => {
  console.error('\nNo se pudo:', e.message || e);
  if (/credential|auth|token/i.test(String(e.message))) {
    console.error('Corre esto y vuelve a intentar:  gcloud auth application-default login');
  }
  process.exit(1);
});
