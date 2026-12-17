import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const strings = await readFile(new URL('./update-strings.js', import.meta.url), 'utf8');
const manager = (await readFile(new URL('./update-manager.js', import.meta.url), 'utf8')).replace('"./update-strings.js"', JSON.stringify('data:text/javascript;base64,'+Buffer.from(strings).toString('base64')));
const {startUpdateManager} = await import('data:text/javascript;base64,'+Buffer.from(manager).toString('base64'));

test('setup signal hides waiting update without relaxing restart safety', async () => {
  let mutation, opened=0, openedHref=null;
  const nodes=[];
  function element(tag) {
    return {tag,style:{},hidden:false,disabled:false,children:[],handlers:{},
      setAttribute(){},addEventListener(name,fn){this.handlers[name]=fn},
      append(...children){this.children.push(...children)},
      click(){if(tag==='a'){opened++;openedHref=this.href}else this.handlers.click?.()},remove(){}};
  }
  const root={dataset:{updateSafe:'true'},lang:'de'};
  const saved = new Map();
  function installGlobal(key,value) {
    saved.set(key,Object.getOwnPropertyDescriptor(globalThis,key));
    Object.defineProperty(globalThis,key,{value,configurable:true,writable:true});
  }
  try {
    installGlobal('document',{documentElement:root,createElement:element,body:{append(...els){nodes.push(...els)}},addEventListener(){},hidden:false});
    installGlobal('navigator',{onLine:true,serviceWorker:{addEventListener(){}}});
    installGlobal('location',{search:'?view=signatures',replace(href){opened++;openedHref=href}});
    installGlobal('MutationObserver',class {constructor(fn){mutation=fn}observe(){}});
    installGlobal('addEventListener',()=>{});
    installGlobal('setInterval',()=>{});
    const worker={state:'installed',postMessage(_,ports){ports[0].postMessage({version:'a'.repeat(64)});ports[0].close()}};
    const registration={waiting:worker,active:{},addEventListener(){},async update(){}};
    startUpdateManager(registration,root);
    const panel=nodes[0],button=panel.children[1],later=panel.children[2];
    assert.match(panel.style.cssText,/top:max/);
    assert.ok(!panel.style.cssText.includes("bottom:"));
    assert.equal(root.dataset.updateState,'waiting');
    assert.equal(panel.hidden,true);
    assert.equal(button.hidden,true);
    button.click();assert.equal(opened,0);
    root.dataset.setupVisible='false';mutation();
    for(let i=0;i<100&&button.disabled;i++)await new Promise(r=>setTimeout(r,5));
    assert.equal(panel.hidden,false);
    assert.equal(button.hidden,false);
    assert.equal(button.disabled,false);
    root.dataset.setupVisible='true';mutation();
    assert.equal(panel.hidden,true);assert.equal(button.hidden,true);
    button.click();assert.equal(opened,0);
    root.dataset.setupVisible='false';root.dataset.updateSafe='false';mutation();
    assert.equal(panel.hidden,false);assert.equal(button.hidden,true);assert.equal(later.hidden,false);
    button.click();assert.equal(opened,0);
    root.dataset.updateSafe='true';mutation();
    assert.equal(panel.hidden,false);assert.equal(button.hidden,false);
    navigator.onLine=false;mutation();
    assert.equal(button.disabled,true);
    button.click();assert.equal(opened,0);
    navigator.onLine=true;mutation();
    button.click();assert.equal(opened,1);
    assert.equal(button.disabled,true);
    button.click();assert.equal(opened,1);
    later.click();assert.equal(panel.hidden,false); // Cannot dismiss while navigation is in progress.
    assert.equal(openedHref,'/private-preview/update/?target='+'a'.repeat(64)+'&lang=de&view=signatures');
    // A fresh document has a fresh Later state. Dismiss even when signed in.
    root.dataset.updateSafe='false';
    startUpdateManager(registration,root);
    const fresh=nodes[1],freshAction=fresh.children[1],freshLater=fresh.children[2];
    assert.equal(fresh.hidden,false);
    assert.equal(freshLater.hidden,false);
    freshLater.click();
    assert.equal(fresh.hidden,true);
    root.dataset.updateSafe='true';mutation();
    assert.equal(fresh.hidden,true);
    freshAction.click();assert.equal(opened,1);
    // Signed-in workspace must verify before handoff; reject stale worker,
    // preparation failure, and duplicate clicks without navigation.
    root.dataset.updateSafe='false';
    root.dataset.updateWorkspace='true';
    let requests=0;
    let mode='deny';
    installGlobal('skolaryWorkspaceUpdateHandler',async (verify,commit)=>{
      requests++;
      assert.equal(commit(),false);
      if(mode==='deny')return false;
      assert.equal(await verify(),true);
      if(mode==='stale'){
        registration.waiting={...worker};
        assert.equal(commit(),false);
        registration.waiting=worker;
        return false;
      }
      assert.equal(commit(),true);
      assert.equal(commit(),false);
      return false;
    });
    startUpdateManager(registration,root);
    const signed=nodes[2], action=signed.children[1];
    for(let i=0;i<100&&action.disabled;i++)await new Promise(r=>setTimeout(r,5));
    assert.equal(signed.hidden,false);
    assert.equal(action.hidden,false);
    const settle=async()=>{for(let i=0;i<100&&action.disabled;i++)await new Promise(r=>setTimeout(r,5));assert.equal(action.disabled,false);};
    action.click();await settle();
    assert.equal(requests,1);assert.equal(opened,1);
    mode='stale';action.click();await settle();
    assert.equal(requests,2);assert.equal(opened,1);
    mode='allow';action.click();action.click();await settle();
    assert.equal(requests,3);assert.equal(opened,2);
    root.dataset.setupVisible='true';mutation();action.click();
    assert.equal(requests,3);
  } finally {
    for(const [key,descriptor] of saved) {
      if(descriptor)Object.defineProperty(globalThis,key,descriptor);
      else delete globalThis[key];
    }
  }
});

test('analytics reports registration checks only to the same admitted workspace',async()=>{
 const saved=new Map(),events=[],reports=[];
 const set=(k,v)=>{saved.set(k,Object.getOwnPropertyDescriptor(globalThis,k));Object.defineProperty(globalThis,k,{value:v,configurable:true,writable:true});};
 const element=()=>({style:{},setAttribute(){},addEventListener(){},append(){}});
 const root={dataset:{setupVisible:'false',updateSafe:'false',updateWorkspace:'true'},lang:'de'};
 let pending,mode='ok';
 const registration={active:{},waiting:null,addEventListener(){},async update(){
   if(mode==='fail')throw Error('fixture');
   if(mode==='pending')await new Promise(r=>pending=r);
 }};
 try{
  set('document',{documentElement:root,createElement:element,body:{append(){}},addEventListener(){},hidden:false});
  set('navigator',{onLine:true,serviceWorker:{addEventListener(){}}});
  set('MutationObserver',class {observe(){}});
  set('addEventListener',(name,fn)=>{if(name==='focus')events.push(fn)});
  set('setInterval',()=>{});
  set('skolaryWorkspaceUpdateHandler',async()=>false);
  set('skolaryUpdateCheckResult',ok=>reports.push(ok));
  startUpdateManager(registration,root);
  await new Promise(r=>setImmediate(r));
  assert.deepEqual(reports,[true]);
  mode='fail';await events[0]();
  assert.deepEqual(reports,[true,false]);
  mode='pending';const run=events[0]();
  globalThis.skolaryUpdateCheckResult=()=>reports.push('new-account');
  pending();await run;
  assert.deepEqual(reports,[true,false]);
  root.dataset.setupVisible='true';mode='ok';await events[0]();
  assert.deepEqual(reports,[true,false]);
 }finally{
  for(const [k,d] of saved){if(d)Object.defineProperty(globalThis,k,d);else delete globalThis[k];}
 }
});
