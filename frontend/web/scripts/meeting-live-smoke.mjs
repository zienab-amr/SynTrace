// OPTIONAL REAL STAGING TEST. Uses two isolated Chromium contexts, the deployed
// API, the real LiveKit SDK/SFU, and the actual capture/AI worker.
// No mock server, login secrets, provider keys, or bypassed certificate checks.
import { chromium } from 'playwright-core';
import { access } from 'node:fs/promises';
import { resolve } from 'node:path';
import { createInterface } from 'node:readline/promises';

const url = process.env.SYNTRACE_TEST_WEB_URL;
const wav = process.env.SYNTRACE_TEST_SPEECH_WAV;
const expected = process.env.SYNTRACE_EXPECT_TRANSCRIPT;
if (!process.argv.includes('--confirm-test-environment') || !url || !wav || !expected) {
  console.error('Use an isolated staging project. Set SYNTRACE_TEST_WEB_URL, SYNTRACE_TEST_SPEECH_WAV and SYNTRACE_EXPECT_TRANSCRIPT, then pass --confirm-test-environment.');
  process.exit(2);
}
const target = new URL(url);
if (target.protocol !== 'https:' && !(target.protocol === 'http:' && ['localhost', '127.0.0.1'].includes(target.hostname))) throw new Error('Use HTTPS or localhost.');
const file = resolve(wav);
await access(file);
const consoleInput = createInterface({ input: process.stdin, output: process.stdout });
const browser = await chromium.launch({
  headless: false,
  ...(process.env.SYNTRACE_CHROME_PATH ? { executablePath: process.env.SYNTRACE_CHROME_PATH } : { channel: 'chrome' }),
  args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--use-file-for-fake-audio-capture=' + file, '--autoplay-policy=no-user-gesture-required'],
});
const title = 'QA live meeting ' + new Date().toISOString();
const guestName = 'QA guest';
const hostContext = await browser.newContext({ permissions: ['camera','microphone'] });
const guestContext = await browser.newContext({ permissions: ['camera','microphone'] });
const host = await hostContext.newPage();
const guest = await guestContext.newPage();
const button = (page, name) => page.getByRole('button', { name, exact: true });
async function assertMedia(page) {
  // Actual incoming video frames must decode and a remote audio track must be active.
  await page.waitForFunction(() => {
    const videos = [...document.querySelectorAll('.lm-video-tile video')];
    const playing = videos.filter(v => v.readyState >= 2 && v.videoWidth > 0 && v.srcObject?.getVideoTracks().some(t => t.readyState === 'live'));
    const remoteAudio = [...document.querySelectorAll('.lm-audio-tracks audio')].some(a => a.srcObject?.getAudioTracks().some(t => t.readyState === 'live'));
    return playing.length >= 2 && remoteAudio;
  }, null, { timeout: 60000 });
}
try {
  await host.goto(target.href);
  await consoleInput.question('Sign in with your staging host account, open Live meetings, choose a disposable TEST project, then press Enter here. A real room will be created. ');
  await host.getByPlaceholder('e.g. Sprint planning').fill(title);
  await button(host, '+ Create meeting').click();
  await host.getByRole('heading', { name: title, exact: true }).waitFor({ timeout: 30000 });
  await button(host, 'Start meeting').click();
  await host.getByRole('radio', { name: 'I consent to transcription', exact: true }).check();
  await button(host, 'Join meeting').click({ timeout: 60000 });
  await host.getByText('Connected securely', { exact: true }).waitFor({ timeout: 60000 });
  await button(host, 'Generate guest link').click();
  const invitation = host.getByLabel('Guest invitation link');
  await invitation.waitFor();
  await guest.goto(await invitation.inputValue());
  await guest.getByLabel('Your name').fill(guestName);
  await guest.getByRole('radio', { name: 'I do not consent to transcription', exact: true }).check();
  await button(guest, 'Continue to meeting').click();
  await guest.getByText('Connected securely', { exact: true }).waitFor({ timeout: 60000 });
  await button(host, 'Turn camera on').click();
  await button(guest, 'Turn camera on').click();
  await button(host, 'Enable microphone').click();
  await button(guest, 'Enable microphone').click();
  await assertMedia(host);
  await assertMedia(guest);
  console.log('PASS: two independent browser sessions received remote media; LiveKit is not mocked.');

  await host.waitForFunction(phrase => document.querySelector('.lm-card--transcript')?.textContent.toLowerCase().includes(phrase.toLowerCase()), expected, { timeout: 180000 });
  console.log('PASS: expected speech reached the actual backend transcript.');
  await host.getByPlaceholder('Ask about this meeting…').fill('What decision was made in this meeting? Answer from the actual transcript.');
  await button(host, 'Ask').click({ timeout: 180000 });
  await host.getByText('Jarvis answer', { exact: true }).waitFor({ timeout: 200000 });
  const answer = await host.locator('.lm-suggestion').filter({ hasText: 'Jarvis answer' }).locator('p').innerText();
  if (!answer.trim()) throw new Error('The AI answer is empty.');
  console.log('PASS: backend returned a non-empty Copilot answer. Review its factual accuracy in the UI.');

  await button(guest, 'Leave meeting').click();
  await guest.getByRole('heading', { name: 'You have left the meeting' }).waitFor();
  await button(host, 'End meeting').click();
  await button(host, 'Open meeting review').waitFor({ timeout: 240000 });
  await button(host, 'Open meeting review').click();
  await host.getByRole('heading', { name: 'Meeting AI', exact: true }).waitFor({ timeout: 60000 });
  console.log('PASS: room ended and final analysis review opened. No Jira publication performed.');
  await consoleInput.question('Inspect the final review, then press Enter to close both browsers. ');
} catch (error) {
  // Never log an exception message containing a guest-link or auth credential.
  console.error('FAIL: real meeting smoke did not complete (' + error.name + '). Inspect the open browser. End the QA room manually if it was created.');
  process.exitCode = 1;
  await consoleInput.question('Press Enter to close both browsers after inspecting. ');
} finally {
  consoleInput.close();
  await browser.close();
}
