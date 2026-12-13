'use strict';
const $ = id => document.getElementById(id);
const ui = {run:null, filter:'pending', topic:'all', busy:false, tick:null, generation:0};
let fields = {};
function el(tag, text, cls) {
  const item = document.createElement(tag);
  if (text != null) item.textContent = text;
  if (cls) item.className = cls;
  return item;
}
function btn(text, action, cls, disabled=false) {
  const b = el('button', text, cls);
  b.type = 'button';
  b.disabled = disabled;
  b.onclick = action;
  return b;
}
const label = s => s.replaceAll('_',' ').replace(/^./, c => c.toUpperCase());
const stamp = day => new Intl.DateTimeFormat('en-IN',{day:'numeric',month:'short',year:'numeric',timeZone:'UTC'}).format(new Date(day));
const filter = (name, arr) => name === 'all' ? arr : name === 'blocked'
  ? arr.filter(c=>!c.eligible && c.decision === 'pending')
  : arr.filter(c=>c.decision === name);
const text = (s, css) => el('p',s,css);
const card = () => el('article', null, 'card');
const warn = s => text(s,'warning');

async function api(path, data) {
  const res = await fetch('/api/v1/research/'+path, {
    method:data ? 'POST':'GET',
    headers:{'Content-Type':'application/json','X-Raaste-Studio':'local'},
    body:data ? JSON.stringify(data) : undefined,
  });
  const json = await res.json();
  if(!res.ok) throw new Error(typeof json.detail === 'string' ? json.detail :
    json.detail?.[0]?.msg || 'Check your input and try again.');
  return json;
}
function message(error) {
  $('message').hidden = !error;
  $('message').textContent = error?.message || '';
}
function pick(id) {
  ui.filter = 'pending';
  ui.topic = 'all';
  load(id);
}
async function load(id=ui.run?.id) {
  clearTimeout(ui.tick);
  const generation = ++ui.generation;
  try {
    const runs = await api('runs');
    const current = runs.find(r=>r.id === id) || runs[0];
    const run = current ? await api('runs/'+current.id) : null;
    if (generation !== ui.generation) return;
    message(null);
    $('runs').replaceChildren();
    runs.forEach(r=>{
      const b = btn(r.destination,()=>pick(r.id),r.id===run.id?'current':'');
      b.append(el('small', label(r.status)+' · '+ stamp(r.created_at)));
      $('runs').append(b);
    });
    if (!run) $('runs').append(text('No drafts yet.','muted'));
    if (run && ui.run?.id !== run.id && run.status === 'published') ui.filter='approved';
    ui.run = run;
    render();
    if (runs.some(r=>['running','queued'].includes(r.status))) {
      ui.tick = setTimeout(()=>{if ($('modal').open || ui.busy) return; load()},6000);
    }
  } catch (e) {
    message(e);
    ui.tick = setTimeout(()=>load(id),12000);
  }
}

function show(title, submit, build, action) {
  const area = $('fields');
  area.replaceChildren();
  $('title').textContent = title;
  $('error').textContent = '';
  $('save').textContent = submit;
  $('save').hidden = !submit;
  build(area);
  $('modal').showModal();
  $('modal').scrollTop = 0;
  $('editor').onsubmit = async e=>{
    e.preventDefault();
    if (ui.busy || !action) return;
    ui.busy = true;
    $('save').disabled = $('close').disabled = $('cancel').disabled = true;
    try {
      const result = await action(Object.fromEntries(new FormData(e.target)));
      $('modal').close();
      if(result?.id && result.id !== ui.run?.id) pick(result.id);
      else {
        if (result?.status === 'published') ui.filter = 'approved';
        await load();
      }
    } catch (error) {
      $('error').textContent = error.message;
    } finally {
      ui.busy = false;
      $('save').disabled = $('close').disabled = $('cancel').disabled = false;
    }
  };
}
function input(parent, name, title, initial='', max=100, type='text', required=true) {
  const l = el('label',title);
  const node = el(type==='textarea'?'textarea':'input');
  node.name = name; node.value = initial; node.required = required; node.maxLength = max;
  if (type!=='textarea') node.type = type;
  l.append(node);
  parent.append(l);
  return node;
}
function select(choices, value, aria) {
  const s = el('select');
  s.setAttribute('aria-label',aria);
  for(const key of choices) s.append(new Option(label(key),key));
  s.value = value; return s;
}
function add() {
  show('Research a destination','Start research',area=>{
    area.append(text('Enter an Indian city. Add the state if another place shares its name.'));
    const city = input(area,'destination','Destination');
    city.placeholder = 'Jaipur, Rajasthan'; city.minLength=2;
    input(area,'languages','Search languages','English, Hindi');
    area.append(text('Ollama will use public web pages to draft six sections. Review each claim before publishing locally.','muted'));
  },data=>api('runs',data));
}
function act(method, data={}) {
  return api('runs/'+ui.run.id+'/'+method,{version:ui.run.version,...data});
}
function review(claims, decision) {
  const approve = decision==='approved';
  const verb = approve?'Approve':decision==='rejected'?'Reject':'Reopen';
  show(verb+(claims.length===1?' finding?':' '+claims.length+' findings?'),verb,area=>{
    area.append(text(approve ? 'Check the exact place, branch, date and value against the evidence. Explain how you verified sensitive or disputed details.' :
      decision==='rejected' ? 'Rejected findings stay in the review history and are excluded from the guide.' : 'The finding will need review again.'));
    for (const c of claims) area.append(text(c.subject+' · '+label(c.field)+' — '+c.value,'item'));
    input(area,'note','Private review note','',500,'textarea',false);
  },({note})=>act('review',{decision,note,ids:claims.map(c=>c.id)}));
}
function correct(c) {
  show(c?'Correct evidence':'Add evidence','Check source',area=>{
    area.append(text('Use a short, exact passage from a public HTTPS page. The server checks it before adding the claim.','muted'));
    const section = select(Object.keys(fields),c?.section||'attractions','Section');
    const field = el('select');
    section.name='section'; field.name='field';
    for(const [title,node] of [['Section',section],['Field',field]]) {
      const l=el('label',title); l.append(node);area.append(l);
    }
    section.onchange = ()=>field.replaceChildren(...fields[section.value].map(f=>new Option(label(f),f)));
    section.onchange();
    if(c)field.value=c.field;
    input(area,'subject','Place or topic',c?.subject,120);
    input(area,'value','Finding',c?.value,400,'textarea');
    input(area,'url','HTTPS source',c?.evidence[0]?.url,1500,'url');
    input(area,'excerpt','Exact passage',c?.evidence[0]?.excerpt,240,'textarea');
  },({section,field,subject,value,url,excerpt})=>act('correct',{section,replaces:c?.id,
      finding:{subject,field,value,evidence:[{url,excerpt}]}}));
}
function retry(section) {
  show('Revisit '+label(section).toLowerCase()+'?', 'Start',area=>{
    area.append(text(section==='recheck'?'Recheck sources expiring in the next two days.':'Run this section again with your local model. New findings need review.'));
    if(section!=='recheck')input(area,'focus','Focus on (optional)','',300,'textarea',false);
  },({focus})=>{ui.filter='pending';return act('retry',{section,focus})});
}
function link(url,matched=true) {
  try{
    const src = new URL(url);
    if(src.protocol!=='https:') return warn('Unsupported link');
    const a=el('a',src.hostname+' ↗  ·  '+(matched?'Excerpt matched':'Excerpt missing'),'source');
    a.href=src.href; a.target='_blank'; a.rel='noreferrer noopener'; return a;
  }catch{return warn('Invalid source link')}
}
function finding(c,editable) {
  const article=card(), top=el('div',null,'titleRow');
  top.append(el('small',label(c.section)+'  /  '+label(c.field)),
    el('span',label(c.status),'tag'+(c.eligible?'':' warn')));
  article.append(top,el('h3',c.subject),text(c.value));
  if (c.reason) article.append(warn(c.reason));
  if (c.status==='conflicting') article.append(warn('Reject the incorrect versions before approving one.'));
  if (!c.reason && c.status==='needs_operator') article.append(warn('An operator or official source is required.'));
  if (c.places?.signal) article.append(text(c.places.signal,'muted'));
  if (!c.evidence.length) article.append(warn('No traceable evidence.'));
  for (const s of c.evidence) {
    article.append(el('blockquote','“'+s.excerpt+'”'),link(s.url,s.matched));
    if (s.reason && s.reason!==c.reason) article.append(warn(s.reason));
  }
  article.append(el('small','Checked '+stamp(c.checked_on)+' · Expires '+stamp(c.expires_on)));
  if(c.review?.note) article.append(text('Editor note · '+c.review.note,'muted'));
  if(editable){
    const actions=el('div',null,'actions');
    actions.append(el('small',label(c.decision)));
    if(c.decision!=='pending')actions.append(btn('Reopen',()=>review([c],'pending')));
    if(c.decision!=='rejected')actions.append(btn('Reject',()=>review([c],'rejected'),'danger'));
    actions.append(btn('Correct',()=>correct(c)));
    if(c.decision!=='approved')actions.append(btn('Approve',()=>review([c],'approved'),'solid',!c.eligible));
    article.append(actions);
  }
  return article;
}
async function preview() {
  try{
    const edition=await act('preview');
    show('Preview '+edition.name,'Publish locally',area=>{
      area.append(text('Only this computer will get the new edition. This replaces the local guide for this city. Valid until '+stamp(edition.expires_on)+'.'));
      if(Object.keys(ui.run.errors).length)area.append(warn('Some searches failed. Check the remaining coverage before you publish.'));
      const research=edition.document.research;
      const groups={attractions:research.attractions, restaurants:edition.document.restaurantResearch.restaurants,...research};
      const display = obj=> Array.isArray(obj) ? obj.map(display).join(' · ') :
        obj && typeof obj==='object' ? Object.entries(obj).filter(([k,v])=>k!=='dietary_tags'&&v!=='unknown')
          .map(([k,v])=>label(k)+' — '+display(v)).join(' · ') : String(obj);
      for (const [section,items] of Object.entries(groups)) {
        if(section==='destination')continue;
        area.append(el('h3',label(section)));
        if(Array.isArray(items)&&!items.length)area.append(text('No approved places.','muted'));
        for(const item of Array.isArray(items)?items:[items])area.append(text(display(item),'item'));
      }
    },()=>act('publish'));
  }catch(e){message(e)}
}
function render() {
  const root=$('content'), r=ui.run;
  root.replaceChildren();
  const hero=el('section',null,'hero');
  root.append(hero);
  if (!r) {
    hero.append(el('span','LOCAL EDITION','eyebrow'),el('h1','Where to next?'),
      text('Start with a city. Review its attractions, food, transport, stays, local tips and seasons alongside the original sources.'));
    const actions=el('div',null,'actions');
    actions.append(btn('Research a destination',add));
    hero.append(actions);return;
  }
  const active=['queued','running'].includes(r.status);
  const editable=['review','failed'].includes(r.status);
  const pending=filter('pending',r.claims), approved=filter('approved',r.claims);
  const blocking=filter('blocked',r.claims);
  hero.append(el('span','LOCAL EDITION  /  '+label(r.status),'eyebrow'),el('h1',r.destination));
  if(active) {
    const n=Object.values(r.sections).filter(x=>['done','error'].includes(x)).length;
    const current=Object.keys(r.sections).find(k=>r.sections[k]==='running');
    hero.append(text(current?'Checking '+label(current).toLowerCase()+'…':'Waiting for the local worker…'));
    const progress=el('progress');
    progress.max=Object.keys(r.sections).length;
    progress.value=n;
    progress.setAttribute('aria-label','Completed sections');
    hero.append(progress,el('small',n+' of '+progress.max+' sections checked. You can leave this tab open.'));
  } else if(r.status==='published')hero.append(text('Published to the local catalogue. No data was sent to Supabase.'));
  else if(editable)hero.append(text('Open the sources and check the claims before approving. A matching quote alone cannot establish accuracy.'));
  const stats=el('div',null,'stats');
  for (const [name,n] of [['findings',r.claims.length],['pending',pending.length],['blocked',blocking.length],['approved',approved.length]]){
    const s=el('span');s.append(el('b',n),name);stats.append(s);
  }
  hero.append(stats);
  if(editable){
    const actions=el('div',null,'actions');
    actions.append(btn('Add evidence',()=>correct()),btn('Preview guide',preview,'solid',!!pending.length||!approved.length));
    root.append(actions);
  }
  const detail=el('details');
  detail.open=!!Object.keys(r.errors).length;
  detail.append(el('summary','Sections and sources · '+r.languages));
  for(const [key,status] of Object.entries(r.sections)){
    const line=el('div',null,'muted');
    if(editable)line.append(btn('Revisit '+label(key).toLowerCase(),()=>retry(key)));
    line.append(label(key)+' · '+label(status)+' · '+(r.errors[key]||String(r.usage[key]?.sources ?? 0)+' sources'));
    detail.append(line);
  }
  if(editable)detail.append(btn('Discard draft',()=>show('Discard this draft?','Discard',area=>{
    area.append(text('The current published guide stays unchanged.'));
  },()=>act('discard')),'danger'));
  root.append(detail);
  const controls=el('div',null,'controls');
  for (const key of ['pending','blocked','approved','rejected','all']){
    controls.append(btn(label(key),()=>{ui.filter=key;render()},ui.filter===key?'current':''));
  }
  const topic=select(['all',...Object.keys(fields)],ui.topic,'Research section');
  topic.options[0].textContent='All sections';
  topic.onchange=()=>{ui.topic=topic.value;render()};
  controls.append(topic);
  root.append(controls);
  const shown=filter(ui.filter,r.claims).filter(c=>ui.topic==='all'||c.section===ui.topic);
  const batch=shown.filter(c=>c.batchable && c.decision==='pending').slice(0,250);
  if(editable && ui.filter==='blocked' && shown.length>1) {
    const blocked=shown.filter(c=>c.status!=='conflicting').slice(0,250);
    if(blocked.length>1)root.append(btn('Review and reject '+blocked.length+' unsupported findings',()=>review(blocked,'rejected')));
  }
  if(editable && batch.length>1)root.append(btn('Review '+batch.length+' official findings together',()=>review(batch,'approved')));
  if(!shown.length){
    const note=card();
    note.append(text(active?'Your first findings will appear here as each section finishes.':
      pending.length===0&&approved.length>0&&editable?'All findings reviewed. You can now preview this edition.':'No findings in this view.','muted'));
    root.append(note);
  }
  for(const c of shown)root.append(finding(c,editable));
}
$('add').onclick=add;
$('refresh').onclick=()=>load();
$('cancel').onclick=$('close').onclick=()=>$('modal').close();
$('modal').oncancel=e=>{if(ui.busy)e.preventDefault()};
$('modal').onclose=()=>{if (!ui.busy)load()};
api('config').then(data=>{
  fields=data.fields;
  $('engine').textContent='Local · '+data.model;
  return load();
}).catch(message);
