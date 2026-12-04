// Isolated origin-local legal receipts; never opens school data or tokens.
// The surrounding document must hold its existing exclusive workspace lease.
export function createLegalReceipts(indexedDB, lease) {
  const name = 'skolary-legal-receipts-v1', table = 'receipts';
  const hash = /^[a-f0-9]{64}$/;
  function active() {
    if (!indexedDB || !lease()) throw Error('Legal receipt storage unavailable');
  }
  function key(scope, fingerprint) {
    if (typeof scope !== 'string' || typeof fingerprint !== 'string' ||
        !hash.test(scope) || !hash.test(fingerprint)) throw Error('Invalid receipt key');
    return scope + ':' + fingerprint;
  }
  function raw(value) {
    return typeof value === 'string' && value.length > 0 && value.length <= 4096;
  }
  function open() {
    active();
    return new Promise((resolve, reject) => {
      let settled = false;
      const request = indexedDB.open(name, 1);
      const timer = setTimeout(() => fail(), 10000);
      function fail() {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        reject(Error('Legal receipt database unavailable'));
      }
      request.onblocked = fail;
      request.onerror = fail;
      request.onupgradeneeded = event => {
        try {
          active();
          if (settled || event.oldVersion !== 0 || event.newVersion !== 1)
            throw Error('Unexpected receipt schema');
          request.result.createObjectStore(table);
        } catch (_) {
          request.transaction.abort();
        }
      };
      request.onsuccess = () => {
        const db = request.result;
        if (settled) { db.close(); return; }
        try {
          active();
          if (db.version !== 1 || db.objectStoreNames.length !== 1 ||
              !db.objectStoreNames.contains(table)) throw Error('Receipt schema mismatch');
          settled = true;
          clearTimeout(timer);
          db.onversionchange = () => db.close();
          resolve(db);
        } catch (_) { db.close(); fail(); }
      };
    });
  }
  async function transact(id, write, expected, replacement) {
    const db = await open();
    try {
      active();
      return await new Promise((resolve, reject) => {
        let tx, timer, result, failure = false;
        try {
          tx = db.transaction(table, write ? 'readwrite' : 'readonly',
            write ? {durability: 'strict'} : undefined);
          if (write && tx.durability !== 'strict') throw Error('Strict durability unavailable');
          timer = setTimeout(() => {
            failure = true;
            try { tx.abort(); } catch (_) {}
          }, 10000);
          tx.oncomplete = () => {
            clearTimeout(timer);
            try {
              active();
              if (failure) throw Error('Receipt transaction unconfirmed');
              resolve(result);
            } catch (_) { reject(Error('Receipt transaction unconfirmed')); }
          };
          tx.onabort = tx.onerror = () => {
            clearTimeout(timer);
            reject(Error('Receipt transaction failed'));
          };
          const store = tx.objectStore(table);
          if (store.keyPath !== null || store.autoIncrement || store.indexNames.length !== 0)
            throw Error('Receipt store schema mismatch');
          const request = store.openCursor(id);
          request.onsuccess = () => {
            try {
              active();
              const cursor = request.result;
              const value = cursor === null ? null : cursor.value;
              if (cursor !== null && !raw(value)) throw Error('Invalid stored receipt');
              if (!write) { result = JSON.stringify({raw:value}); return; }
              if (value !== expected) { result = false; return; }
              store.put(replacement, id);
              result = true;
            } catch (_) {
              failure = true;
              try { tx.abort(); } catch (_) {}
            }
          };
        } catch (_) {
          clearTimeout(timer);
          try { tx?.abort(); } catch (_) {}
          reject(Error('Receipt transaction unavailable'));
        }
      });
    } finally { db.close(); }
  }
  return Object.freeze({
    async read(scope, fingerprint) {
      return transact(key(scope, fingerprint), false);
    },
    async compareWrite(scope, fingerprint, expected, replacement) {
      if ((expected !== null && !raw(expected)) || !raw(replacement))
        throw Error('Invalid receipt payload');
      return transact(key(scope, fingerprint), true, expected, replacement);
    }
  });
}
