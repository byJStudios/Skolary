// Pinned to sqlite3 3.9.1 / sqflite_common_ffi_web 1.2.0 VFS layout.
// Only scoped metadata keys are queried; never open a missing VFS or
// initialize SQLite to decide whether an account is new.
export function createSchoolStorageProbe(idb, keyRange, lease) {
  const name='sqflite_databases';
  function active(){try{return !!lease();}catch{return false;}}
  async function inspect(scope) {
    if(typeof scope!=='string'||!/^school_[a-f0-9]{64}\.sqlite$/.test(scope)||
       !active()||!idb||!keyRange||typeof idb.databases!=='function')return 'unknown';
    try {
      let timer;
      const databases=await Promise.race([
        idb.databases(),
        new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('timeout')),10000);})
      ]).finally(()=>clearTimeout(timer));
      if(!active()||!Array.isArray(databases)||
         databases.some(v=>!v||typeof v.name!=='string'))return 'unknown';
      const entries=databases.filter(v=>v.name===name);
      if(entries.length===0)return 'absent';
      if(entries.length!==1||entries[0].version!==1)return 'unknown';
      const db=await new Promise((resolve,reject)=>{
        let done=false;
        const request=idb.open(name,1);
        const timer=setTimeout(()=>fail(),10000);
        function fail(){if(done)return;done=true;clearTimeout(timer);reject(Error('unavailable'));}
        request.onblocked=request.onerror=fail;
        request.onupgradeneeded=()=>{try{request.transaction.abort();}finally{fail();}};
        request.onsuccess=()=>{
          const db=request.result;
          if(done||!active()){db.close();fail();return;}
          done=true;clearTimeout(timer);db.onversionchange=()=>db.close();resolve(db);
        };
      });
      try {
        if(!active()||db.version!==1||db.objectStoreNames.length!==2||
           !db.objectStoreNames.contains('files')||!db.objectStoreNames.contains('blocks'))return 'unknown';
        const digest=scope.slice(7,-7);
        const main='/private_preview_v1_'+scope;
        const prefixes=[main,'/skolary_revision_v1_'+digest+'.sqlite',
          '/skolary_private_sync_v1_'+digest+'.sqlite','/'+scope];
        return await new Promise((resolve,reject)=>{
          const tx=db.transaction('files','readonly');
          const timer=setTimeout(()=>{try{tx.abort();}catch{}reject(Error('timeout'));},10000);
          let found=false, count=0;
          tx.onabort=tx.onerror=()=>{clearTimeout(timer);reject(Error('metadata unavailable'));};
          tx.oncomplete=()=>{clearTimeout(timer);resolve(!active()?'unknown':found?'present':count>0?'related':'absent');};
          try{
            const store=tx.objectStore('files');
            if(store.keyPath!==null||!store.autoIncrement||store.indexNames.length!==1)throw Error('schema');
            const index=store.index('fileName');
            if(index.keyPath!=='name'||!index.unique||index.multiEntry)throw Error('schema');
            const exact=index.getKey(main);
            exact.onsuccess=()=>{found=exact.result!==undefined;};
            for(const prefix of prefixes){
              const req=index.count(keyRange.bound(prefix,prefix+'\uffff'));
              req.onsuccess=()=>{count+=req.result;};
            }
          }catch(e){try{tx.abort();}catch{}clearTimeout(timer);reject(e);}
        });
      } finally {db.close();}
    } catch {return 'unknown';}
  }
  return Object.freeze({inspect});
}
