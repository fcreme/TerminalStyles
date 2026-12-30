'use strict';
const get = id => document.getElementById(id);
const names = Object.keys(palettes);
const ansi = ['black','red','green','yellow','blue','purple','cyan','white'];
const colors = ansi.concat(ansi.map(k => 'bright' + k[0].toUpperCase() + k.slice(1)));
const keys = ['background','foreground','cursorColor','selectionBackground', ...colors];
const hex = /^#[0-9a-f]{6}$/i;
const params = new URLSearchParams(location.search);
const left = get('left'), right = get('right'), suffix = get('name');
const fields = new Map();
const drafts = new Map();
let draft, activeBase;

for (const [select, panel] of [[left,'reference'],[right,'draft']]) {
  names.forEach(name => select.add(new Option(name,name)));
  get(panel).append(get('sample').content.cloneNode(true));
  const strip = get(panel).querySelector('.strip');
  for (const key of colors) {
    const chip = document.createElement('span');
    chip.title = key;
    strip.append(chip);
  }
}

function luminance(value) {
  const [r,g,b] = value.slice(1).match(/../g).map(pair => {
    const x = parseInt(pair,16)/255;
    return x <= .04045 ? x/12.92 : ((x+.055)/1.055)**2.4;
  });
  return .2126*r + .7152*g + .0722*b;
}

function preview(panel, name, palette) {
  const root = get(panel);
  const term = root.querySelector('.terminal');
  term.style.backgroundColor = palette.background;
  term.style.color = palette.foreground;
  term.querySelectorAll('b,strong,span[class]').forEach(el => {
    if (el.className === 'selection') el.style.backgroundColor = palette.selectionBackground;
    else if (el.className === 'cursor') el.style.backgroundColor = palette.cursorColor;
    else el.style.color = palette[el.className];
  });
  term.querySelectorAll('.strip span').forEach((chip,i) => {
    chip.style.backgroundColor = palette[colors[i]];
  });
  const a = luminance(palette.foreground), b = luminance(palette.background);
  const contrast = (Math.max(a,b)+.05)/(Math.min(a,b)+.05);
  root.querySelector('.stats span').textContent = 'Text ' + contrast.toFixed(2) + ':1' +
    (contrast < 4.5 ? ' · Low contrast' : '');
  if (panel === 'draft') {
    const mini = document.querySelector('.mini');
    mini.style.backgroundColor = palette.background;
    mini.style.color = palette.foreground;
    mini.querySelector('b').style.color = palette.cursorColor;
    mini.querySelector('i').style.color = palette.purple;
    get('ratio').textContent = contrast.toFixed(2) + ':1';
  }
  root.querySelector('a').href = '../themes/' + name + '/';
}

function validate() {
  const valid = suffix.validity.valid && keys.every(k => fields.get(k).text.validity.valid);
  get('error').textContent = valid ? '' : suffix.validity.valid ?
    'Enter each color as # followed by six hex digits.' :
    'Use 1–48 lowercase letters, digits or hyphens. Start with a letter or digit.';
  for (const id of ['share','scheme','theme']) get(id).disabled = !valid;
  get('folder').textContent = valid ? 'my-' + suffix.value : '…';
  get('run').textContent = valid ? 'tstyles my-' + suffix.value : '…';
  get('message').textContent = '';
  get('url').hidden = true;
}

for (const key of keys) {
  const field = document.createElement('div');
  field.className = 'field';
  const label = document.createElement('label');
  const title = key.replace(/([A-Z])/g,' $1').toLowerCase();
  label.textContent = key === 'selectionBackground' ? 'Selection' : title[0].toUpperCase()+title.slice(1);
  label.htmlFor = key;
  const picker = document.createElement('input');
  picker.type = 'color';
  picker.setAttribute('aria-label','Pick ' + title);
  const text = document.createElement('input');
  text.type = 'text';
  text.id = key;
  text.pattern = '#[0-9a-fA-F]{6}';
  text.spellcheck = false;
  text.required = true;
  field.append(picker,label,text);
  fields.set(key,{picker,text});
  get('fields').append(field);
  field.addEventListener('input', event => {
    const value = event.target.value;
    if (hex.test(value)) {
      draft[key] = value;
      picker.value = value;
      text.value = value;
      preview('draft',right.value,draft);
    }
    validate();
  });
}

function loadDraft(overrides = {}) {
  activeBase = right.value;
  draft = {...palettes[right.value], ...overrides};
  for (const [key,{picker,text}] of fields) picker.value = text.value = draft[key];
  preview('draft',right.value,draft);
  validate();
}

function restore() {
  const data = new URLSearchParams(location.hash.slice(1));
  const base = data.get('b') || params.get('base');
  right.value = names.includes(base) ? base : 'neon-rain';
  left.value = names.includes(data.get('a')) ? data.get('a') : right.value === 'eva' ? 'rain' : 'eva';
  suffix.value = data.get('name') || right.value;
  const edits = {};
  for (const key of keys) {
    if (hex.test(data.get(key))) edits[key] = data.get(key);
  }
  preview('reference',left.value,palettes[left.value]);
  loadDraft(edits);
}

left.onchange = () => {
  preview('reference',left.value,palettes[left.value]);
  validate();
};
right.onchange = () => {
  drafts.set(activeBase,{suffix:suffix.value, colors:draft});
  const saved = drafts.get(right.value);
  suffix.value = saved ? saved.suffix : right.value;
  loadDraft(saved?.colors);
};
suffix.oninput = validate;
get('reset').onclick = () => loadDraft();
window.addEventListener('hashchange',restore);
restore();

get('share').onclick = async () => {
  const link = new URL(location.href);
  link.search = '';
  const state = new URLSearchParams({a:left.value,b:right.value,name:suffix.value});
  for (const k of keys) if (draft[k] !== palettes[right.value][k]) state.set(k,draft[k]);
  link.hash = state.toString();
  try {
    await navigator.clipboard.writeText(link.href);
    get('message').textContent = 'Comparison link copied.';
  } catch {
    const url = get('url');
    url.value = link.href;
    url.hidden = false;
    url.select();
    get('message').textContent = 'Copy the selected link.';
  }
};

function download(file, data) {
  const blob = new Blob([JSON.stringify(data,null,2)+'\n'],{type:'application/json'});
  const anchor = document.createElement('a');
  anchor.href = URL.createObjectURL(blob);
  anchor.download = file;
  anchor.click();
  setTimeout(() => URL.revokeObjectURL(anchor.href),30000);
}

get('scheme').onclick = () => download('scheme.json',{name:'my-'+suffix.value,...draft});
get('theme').onclick = () => download('theme.json',{colorScheme:'my-'+suffix.value});
