import {readFile} from 'node:fs/promises';
import {pathToFileURL} from 'node:url';
import {createHash} from 'node:crypto';
import {setTimeout as wait} from 'node:timers/promises';
const [module, artifact] = process.argv.slice(2);
const {JSDOM} = await import(pathToFileURL(module));
const source = await readFile(artifact);
const w = new JSDOM('<!doctype html><body><main></main></body>', {pretendToBeVisual:true, runScripts:'outside-only', url:'http://localhost/fixture.html'}).window;
w.SVGStyleElement ??= class extends w.SVGElement {};
w.SVGTextElement ??= class extends w.SVGElement {};
w.eval(source.toString());
const weak = [];
const create = () => {
  const main = w.document.querySelector('main');
  for (let i=0; i<40; i++) {
    const host = w.document.createElement('div');
    host.className = 'host';
    const root = host.attachShadow({mode:'open'});
    root.innerHTML = '<style>p { color: #560d43; }</style><p style="background-color:#e8d8e0">Shadow sample</p>';
    main.append(host);
    weak.push([host, root, root.querySelector('p')].map(x => new WeakRef(x)));
  }
};
create();
if (!process.env.SHADOW_RENDERER_OFF) w.DarkReader.enable({});
await wait(150);
const rendered = [...w.document.querySelectorAll('.host')].reduce((count, host) => count + Number(host.shadowRoot.querySelectorAll('.darkreader').length > 0), 0);
w.document.querySelector('main').replaceChildren();
async function snapshot() {
  for (let i=0; i<12; i++) {
    await wait(20);
    global.gc();
  }
  return [0,1,2].map(j=>weak.reduce((count,row)=>count+Number(Boolean(row[j].deref())),0));
}
const active = await snapshot();
w.DarkReader.disable();
const disabled = await snapshot();
console.log(JSON.stringify({node:process.version, renderer:createHash('sha256').update(source).digest('hex'), rendered, active, disabled, counts:['hosts','roots','children']}));
w.close();
