import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {chromium} from 'playwright-core';
import {createServer} from 'vite';
import react from '@vitejs/plugin-react';
import {review} from './review.mjs';

const home = process.env.RUNNER_TEMP+'/meeting/';
const app = 'http://127.0.0.1:18993';
const server = await createServer({configFile:false, envFile:false, plugins:[react()],
  server:{host:'127.0.0.1', port:4173, strictPort:true, hmr:false,
    https:{key:readFileSync(home+'key.pem'),cert:readFileSync(home+'cert.pem')},
    proxy:{'/api':app,'/lab':app,'/hubs':{target:app,ws:true},'/rtc':{target:'http://127.0.0.1:7880',ws:true}}}});
await server.listen();
const browser = await chromium.launch({executablePath:process.env.CHROME_BIN,headless:true,
  args:['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream','--autoplay-policy=no-user-gesture-required']});
let stage='start';
try {
  const page = await browser.newPage({ignoreHTTPSErrors:true, permissions:['microphone','camera']});
  page.setDefaultTimeout(22000);
  const failures=[];
  let created=0, joined=false, finished=false, id='', attempts=0;
  const button = name => page.getByRole('button',{name,exact:typeof name==='string'});
  const step = s => {stage=s; console.log('LAB web',s);};
  page.on('pageerror', e=>{failures.push(e.name);console.log('LAB web exception',e.name);});
  page.on('response', res=>{
    const url = new URL(res.url());
    if (res.status()>=400) console.log('LAB web HTTP',res.status(),url.pathname.replace(/[0-9a-f-]{24,}/ig,'room'));
  });
  await page.route('**/*',async route=>{
    const req=route.request(), url=new URL(req.url()), p=url.pathname, method=req.method();
    if (url.origin!=='https://127.0.0.1:4173') return route.abort();
    try {
      if(p.startsWith('/api/meetings/')) {
        if (p.endsWith('/execute')) {
          assert.equal(++attempts,1);
          const result=await route.fetch();
          assert.equal(result.status(),200);
          const body=await result.json();
          assert.equal(body.jiraKey,'LAB-101');
          assert.equal(body.state,'completionPending');
          // Read back the transaction after losing the response on its way to the browser.
          await new Promise(r=>setTimeout(r,1200));
          return await route.abort('connectionreset');
        }
        if (p.endsWith('/prepare')) {
          const result=await route.fetch();
          assert.equal(result.status(),200);
          const prep=await result.json();
          assert.equal(prep.projectKey,'LAB');
          assert.equal(prep.readyForStaging,true);
          await new Promise(r=>setTimeout(r,900));
          return await route.fulfill({response:result});
        }
        return route.continue();
      }
      if(!p.startsWith('/api/meeting-rooms')) return route.continue();
      if(p==='/api/meeting-rooms' && method==='POST'){
        assert.equal(++created,1);
        const result=await route.fetch();
        assert.equal(result.status(),201);
        id=(await result.json()).id;
        return await route.fulfill({response:result});
      }
      if(!id || !p.startsWith('/api/meeting-rooms/'+id)) return route.continue();
      if(p.endsWith('/join')){
        assert.equal(req.postDataJSON().transcriptionConsent,true);
        const result=await route.fetch();
        assert.equal(result.status(),200);
        const data=await result.json();
        assert.equal(data.transcriptionConsent,true);
        assert.ok(data.participantToken);
        joined=true;
        // Test-only TLS termination in front of the same loopback LiveKit process.
        return await route.fulfill({json:{...data,serverUrl:'wss://127.0.0.1:4173'}});
      }
      if(p.endsWith('/end')){
        const result=await route.fetch();
        assert.equal(result.status(),200);
        finished=true;
        return await route.fulfill({response:result});
      }
      if(p.endsWith('/finalization') && finished){
        const result=await route.fetch();
        assert.equal(result.status(),200);
        const state=await result.json();
        assert.equal(state.meetingId,id);
        return await route.fulfill({json:{...state,processingStatus:'Completed',analysisSourceId:review.source}});
      }
      if(p.endsWith('/copilot') && joined && !finished){
        const result=await route.fetch();
        assert.equal(result.status(),200);
        return await route.fulfill({json:{...await result.json(),suggestions:review.suggestions}});
      }
      if(p.endsWith('/copilot/wrap-up')){
        // A real delay greater than the normal HTTP timeout catches regressions.
        await new Promise(r=>setTimeout(r,21000));
        return await route.fulfill({json:{meetingId:id,suggestions:review.suggestions}});
      }
      return route.continue();
    }catch(e){
      console.log('LAB contract failed',method,p.split('/').at(-1),e.name,e.actual && typeof e.actual==='number'?e.actual:'');
      failures.push(e.name);
      return route.fulfill({status:500,json:{message:'Lab contract mismatch'}});
    }
  });
  await page.goto('https://127.0.0.1:4173/meeting-lab.html');
  await page.waitForFunction(()=>typeof window.startLab==='function');
  const login=JSON.parse(readFileSync(home+'device.json','utf8'));
  const pid=await page.evaluate(p=>window.startLab(p),login.LAB_HOST_PASS);
  assert.ok(pid);
  step('login and hub connected');
  const create=button(/Create meeting/i);
  assert.ok(await create.isDisabled());
  await page.getByPlaceholder('e.g. Sprint planning').fill('Inventory automation');
  await create.click();
  await button('Start meeting').click();
  step('created and started');
  assert.ok(await button('Join meeting').isDisabled());
  await page.getByRole('radio',{name:'I consent to transcription',exact:true}).check();
  await button('Join meeting').click();
  await page.getByText('Connected securely',{exact:true}).waitFor();
  await button('Enable microphone').click();
  await button('Mute microphone').click();
  await page.waitForFunction(v=>window.roomEvents.some(x=>x.id===v && x.status==='Active'),id);
  step('consent, LiveKit microphone and active hub event');
  await button('Wrap up meeting Copilot').click();
  await page.waitForFunction(()=>document.querySelectorAll('.lm-suggestion').length===6,null,{timeout:32000});
  await page.waitForFunction(()=>!Array.from(document.querySelectorAll('button')).find(b=>b.textContent.includes('Wrap up meeting Copilot'))?.disabled,null,{timeout:32000});
  for(const label of ['Ask Client','Missing','Conflict','Reminder','Unverified','Risk']){
    const card=page.locator('.lm-suggestion').filter({has:page.getByText(label,{exact:true})});
    assert.equal(await card.count(),1);
    if(label==='Conflict'||label==='Reminder'){
      await card.locator('summary').click();
      assert.ok(await card.locator('details p').isVisible());
    }
  }
  step('six evidence cards, sources and slow wrap');
  await button('End meeting').click();
  await page.waitForFunction(v=>window.roomEvents.some(x=>x.id===v && x.status==='Ended'),id);
  await button('Open meeting review').click();
  step('opened final review');
  const decision=page.getByRole('combobox',{name:/Review The backend/});
  await decision.selectOption('approve');
  assert.equal(await button('Approve draft').count(),0);
  await button(/Save evidence review decisions/).click();
  await button('Approve draft').waitFor();
  assert.equal(await button('Open Jira publication').count(),0);
  await button('Approve draft').click();
  await button('Open Jira publication').click();
  await button('Prepare publication').click();
  const stageButton=button('Stage publication plan');
  await stageButton.waitFor();
  assert.ok(await stageButton.isDisabled());
  const confirm=page.getByRole('checkbox',{name:/I reviewed this exact/});
  await confirm.check();
  await button('Re-validate selections').click();
  await button('Validating…').waitFor();
  assert.ok(await confirm.isDisabled());
  assert.ok(await stageButton.isDisabled());
  await button('Re-validate selections').waitFor();
  assert.equal(await confirm.isChecked(),false);
  await confirm.check();
  await stageButton.click();
  const send=button('Send this step to Jira');
  await send.waitFor();
  assert.equal(attempts,0);
  step('separate evidence, draft and plan approvals');
  await send.click();
  await button('Processing…').waitFor();
  assert.ok(await button('Refresh publication status').isDisabled());
  await button('Acknowledge AI completion').click();
  await page.getByText(/Publication status .*completed/).waitFor();
  await button('Refresh publication status').click();
  assert.equal(await send.count(),0);
  assert.deepEqual(failures,[]);
  assert.equal(attempts,1);
  step('one simulated Jira dispatch, lost response, completion and no replay');
}catch(e){
  console.log('LAB web failure at',stage,e.name,e.stack?.split('\n').filter(l=>l.includes('browser.mjs')).map(l=>l.match(/mjs:(\d+)/)?.[1]));
  process.exitCode=1;
}finally{
  await browser.close();await server.close();
}
