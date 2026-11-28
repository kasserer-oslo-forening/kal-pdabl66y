// Kjøres av appen i GTPS-fanen (innlogget). Henter alle lok med posisjon (bare lesing).
const r = await fetch('/vehicle_positions/1?after=' + encodeURIComponent(new Date(0).toISOString()) + '&_=' + Date.now(), { credentials: 'same-origin' });
if (!r.ok) throw new Error('GTPS svarte ' + r.status);
const j = await r.json();
return (j || []).map((v) => {
  const s = v.vehicleStatus || {};
  return { id: String(v.locationId), navn: v.locationName || s.vehicleName || '', tog: v.subLocationName || '',
    lat: s.lat || 0, lng: s.lng || 0, ved: s.atStation || '', forrige: s.lastStation || '', neste: s.nextStation || '',
    fart: s.speed || 0, tid: s.timestamp || 0 };
});
