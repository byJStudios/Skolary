import { DurableObject } from 'cloudflare:workers';
import { createRegistry, handleRequest, publicFailure } from './pilot-authority-worker-core.mjs';
import { verifyAdmissionToken, resolveAdmissionLogin, handleAdmissionRequest } from './pilot-admission.mjs';
import { claimVerifiedWebAccount } from './pilot-web-admission.mjs';
import { handleOwnerOta, isOwnerOtaPath } from './owner-ota-worker.mjs';
import { handleAnalyticsRequest } from './product-analytics.mjs';

// One fixed EU-jurisdiction object per pilot. The live deployment remains
// separately gated; alarms remove expired idempotency receipts and analytics rows.
export class PilotRegistry extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      this.registry = await createRegistry(ctx.storage, env, Date.now,
        deadline => this.armReceiptCleanup(deadline));
      // Preserve an earlier alarm; arm the earliest pending cleanup deadline.
      const deadline = this.registry.nextCleanupDeadline();
      if (deadline !== null) await this.armReceiptCleanup(deadline);
    });
  }
  async armReceiptCleanup(deadline) {
    const current = await this.ctx.storage.getAlarm();
    if (current === null || current > deadline) {
      await this.ctx.storage.setAlarm(Math.max(Date.now(), deadline));
    }
  }
  async alarm() {
    await this.registry.pruneReceipts();
    await this.registry.pruneAnalytics();
    const deadline = this.registry.nextCleanupDeadline();
    if (deadline !== null) await this.armReceiptCleanup(deadline);
  }
  async admit(token,session=null) {
    // A signed dedicated API token is mandatory. The new Web flow is separately gated.
    const directory=this.env.SKOLARY_ADMISSION_DIRECTORY_ENABLED==='true';
    const config={tenant:this.env.SKOLARY_TENANT,clientId:this.env.SKOLARY_CLIENT_ID,audience:this.env.SKOLARY_ADMISSION_AUDIENCE,secret:this.env.SKOLARY_ADMISSION_OBO_SECRET,requireMember:directory};
    if(this.env.SKOLARY_ADMISSION_ENABLED!=='true'||!config.audience) return {status:503,body:{error:'admission_unavailable'}};
    try {
      const principal=await verifyAdmissionToken(token,config);
      if(directory){
        if(session!==null)return {status:400,body:{error:'invalid_admission_request'}};
        return {status:200,body:{result:await this.registry.admitAccount(principal)}};
      }
      if(this.env.SKOLARY_ADMISSION_WEB_BINDING_ENABLED==='true'){
        return await claimVerifiedWebAccount(principal,{registry:this.registry,broker:this.env.WEB_ADMISSION_BINDING,session});
      }
      if(session!==null)return {status:400,body:{error:'invalid_admission_request'}};
      try{return {status:200,body:{result:await this.registry.admitAccount(principal)}};}
      catch(error){if(error?.message!=='admission_binding_required')throw error;}
      const login=await resolveAdmissionLogin(token,principal,config);
      return {status:200,body:{result:await this.registry.admitAccount(principal,login)}};
    } catch(error) {
      if(error?.message==='admission_unauthorized') return {status:403,body:{error:'admission_denied'}};
      return publicFailure(error);
    }
  }
    async analyticsPreference(token,request) {
      try {
        const principal=await verifyAdmissionToken(token,{
          tenant:this.env.SKOLARY_TENANT,clientId:this.env.SKOLARY_CLIENT_ID,
          audience:this.env.SKOLARY_ADMISSION_AUDIENCE,requireMember:true,
        });
        return {status:200,body:{result:await this.registry.analyticsPreference(principal,request)}};
      }catch(error){
        if(error?.message==='admission_unauthorized')return {status:403,body:{error:'analytics_denied'}};
        return publicFailure(error);
      }
    }
  async ingestAnalytics(token,report) {
    if(!this.registry.analyticsEnabled)return {status:404,body:{error:'not_found'}};
    try {
      const principal=await verifyAdmissionToken(token,{
        tenant:this.env.SKOLARY_TENANT,clientId:this.env.SKOLARY_CLIENT_ID,
        audience:this.env.SKOLARY_ADMISSION_AUDIENCE,requireMember:true,
      });
      return {status:200,body:{result:await this.registry.ingestAnalytics(principal,report)}};
    } catch(error) {
      if(error?.message==='admission_unauthorized')return {status:403,body:{error:'analytics_denied'}};
      return publicFailure(error);
    }
  }
  async execute(envelope) {
    try {
      return { status: 200, body: { result: await this.registry.execute(envelope) } };
    } catch (error) {
      return publicFailure(error);
    }
  }
}

export default {
  async fetch(request, env) {
    if(isOwnerOtaPath(new URL(request.url).pathname)) return handleOwnerOta(request,env);
    if(new URL(request.url).pathname==='/v1/analytics/preference'){
        // Keep withdrawals possible even during a collection shutdown.
        return handleAnalyticsRequest(request,
          env.SKOLARY_ADMISSION_ENABLED==='true'&&env.SKOLARY_ADMISSION_DIRECTORY_ENABLED==='true',
          (token,choice)=>env.PILOT_REGISTRY.jurisdiction('eu').getByName('skolary-pilot-v1').analyticsPreference(token,choice),Date.now,true);
      }
    if(new URL(request.url).pathname==='/v1/analytics/daily'){
      return handleAnalyticsRequest(request,
        env.SKOLARY_ANALYTICS_ENABLED==='true'&&env.SKOLARY_ADMISSION_ENABLED==='true'&&env.SKOLARY_ADMISSION_DIRECTORY_ENABLED==='true',
        (token,report)=>env.PILOT_REGISTRY.jurisdiction('eu').getByName('skolary-pilot-v1').ingestAnalytics(token,report));
    }
    if(new URL(request.url).pathname==='/v1/admission/claim') {
      return handleAdmissionRequest(request, env.SKOLARY_ADMISSION_ENABLED==='true',
        (token,session)=>env.PILOT_REGISTRY.jurisdiction('eu').getByName('skolary-pilot-v1').admit(token,session),
        env.SKOLARY_ADMISSION_WEB_BINDING_ENABLED==='true');
    }
    return handleRequest(request, (envelope) =>
      env.PILOT_REGISTRY.jurisdiction('eu').getByName('skolary-pilot-v1').execute(envelope));
  },
};
