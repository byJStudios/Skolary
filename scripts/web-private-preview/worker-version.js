// Updates never force an active worker to surrender a live workspace.
export async function workerVersion(worker, timeout = 2500) {
  if (!worker) return null;
  return new Promise(resolve => {
    const channel = new MessageChannel();
    const finish = value => {
      clearTimeout(timer);
      channel.port1.close();
      resolve(typeof value === "string" && /^[a-f0-9]{64}$/.test(value) ? value : null);
    };
    const timer = setTimeout(() => finish(null), timeout);
    channel.port1.onmessage = event => finish(event.data?.version);
    try { worker.postMessage({type:"SKOLARY_STATIC_VERSION"}, [channel.port2]); }
    catch { finish(null); }
  });
}
