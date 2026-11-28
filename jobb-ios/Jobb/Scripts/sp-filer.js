// Kjøres av appen i SharePoint-fanen (innlogget). Argumenter: tog (tognummer), dato (ÅÅÅÅ-MM-DD).
// Henter vognopptaket for toget (nyeste fil som starter med tognummeret) og dagens
// vendingslister. Returnerer PDF-ene som base64, så appen kan lese dem med PDFKit/Vision.
const SITE = '/sites/OperativdriftsinformasjonCN';
const H = { headers: { Accept: 'application/json;odata=nometadata' } };
const [y, m, d] = String(dato).split('-');
const dd = d + '.' + m + '.' + y;
const files = async (folder) => {
  const u = SITE + "/_api/web/GetFolderByServerRelativeUrl('" + folder.replace(/'/g, "''").replace(/#/g, '%23') + "')/Files?$select=Name,ServerRelativeUrl,TimeLastModified";
  const r = await fetch(u, H);
  if (r.status === 404) return [];
  if (!r.ok) throw new Error('SharePoint svarte ' + r.status);
  return (await r.json()).value || [];
};
const b64 = async (url) => {
  const blob = await (await fetch(encodeURI(url))).blob();
  return await new Promise((res, rej) => { const fr = new FileReader(); fr.onload = () => res(String(fr.result).split(',')[1]); fr.onerror = rej; fr.readAsDataURL(blob); });
};
const out = { vognopptak: null, vending: [] };
if (tog) {
  const vo = (await files(SITE + '/Delte dokumenter/Vognopptak-uppgift til förare/' + dd))
    .filter((f) => f.Name.startsWith(String(tog) + ' ') && /\.pdf$/i.test(f.Name))
    .sort((a, b) => String(b.TimeLastModified).localeCompare(String(a.TimeLastModified)));
  if (vo.length) out.vognopptak = { navn: vo[0].Name, data: await b64(vo[0].ServerRelativeUrl) };
}
if (medVending) {
  const order = ['alnabru', 'utestasjoner', 'diesel', 'are'];
  const vl = (await files(SITE + '/Delte dokumenter/Vendingslister/' + dd)).filter((f) => /\.pdf$/i.test(f.Name))
    .sort((a, b) => { const ia = order.findIndex((o) => a.Name.toLowerCase().startsWith(o)), ib = order.findIndex((o) => b.Name.toLowerCase().startsWith(o)); return (ia < 0 ? 9 : ia) - (ib < 0 ? 9 : ib); });
  for (const f of vl) out.vending.push({ navn: f.Name, data: await b64(f.ServerRelativeUrl) });
}
return out;
