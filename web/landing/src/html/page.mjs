// The whole page: head (meta, OG, canonical), header, the Mono hero, the live demo (the real web app in an iframe,
// loaded on demand), four stories, install and footer. `renderPage` is pure: the build script passes the target
// (prod, beta or preview) and writes the string.
import { APP_ICON, PROV } from '../data.mjs';
import { hic, ic, sprite, tile } from '../icons.mjs';
import { mascot } from './mascots.mjs';

export const SITE = 'https://zptah.app';
export const BETA_SITE = 'https://beta.zptah.app';
export const PREVIEW_SITE = 'https://zptah-preview.hypercoding.dev';
const TITLE = 'zptah - your coding agents, on every screen';
const DESCRIPTION =
  'zptah is an open source app that runs Claude Code, Codex, Cursor and 8 more coding agents side by side, gives you Monos that work for you, and follows you to your phone, the cloud and remote hosts.';
const OG_DESCRIPTION = 'Run every coding agent side by side, hand work to Monos, and approve from your phone. Desktop, web, cloud and SSH.';

const brew = 'brew install --cask hhoangg/zptah/zptah';
const RELEASES = 'https://github.com/hhoangg/zptah/releases';
const REPO = 'https://github.com/hhoangg/zptah';

/** Where the web app lives for a target: relative on the official host, absolute on the beta and preview hosts. */
export function appLinks(target) {
  const base = target === 'prod' ? '' : SITE;
  return { login: `${base}/login`, register: `${base}/register`, privacy: `${base}/privacy` };
}

const copyBtn = (cls = '') =>
  `<div class="brew ${cls}"><code><span class="dim">$</span> ${brew}</code><button type="button" class="copy" data-copy="${brew}" aria-label="Copy the install command">${hic('copy')}<span>Copy</span></button></div>`;

function head(target, site) {
  const origin = target === 'beta' ? BETA_SITE : target === 'preview' ? PREVIEW_SITE : site;
  const lines = [
    '<meta charset="utf-8">',
    '<meta name="viewport" content="width=device-width,initial-scale=1">',
    '<meta name="zptah-page" content="landing">',
    `<title>${TITLE}</title>`,
    `<meta name="description" content="${DESCRIPTION}">`,
    '<meta name="theme-color" content="#08080c">',
    '<meta name="color-scheme" content="dark">',
  ];
  if (target !== 'prod') lines.push('<meta name="robots" content="noindex, nofollow">');
  else lines.push(`<link rel="canonical" href="${site}/">`);
  lines.push(
    '<link rel="icon" href="/favicon.ico" sizes="32x32">',
    '<link rel="icon" href="/favicon.svg" type="image/svg+xml">',
    '<link rel="apple-touch-icon" href="/apple-touch-icon.png" sizes="180x180">',
    '<meta property="og:type" content="website">',
    '<meta property="og:site_name" content="zptah">',
    `<meta property="og:title" content="${TITLE}">`,
    `<meta property="og:description" content="${OG_DESCRIPTION}">`,
    `<meta property="og:url" content="${origin}/">`,
    `<meta property="og:image" content="${origin}/landing/og.png">`,
    '<meta property="og:image:type" content="image/png">',
    '<meta property="og:image:width" content="1200">',
    '<meta property="og:image:height" content="630">',
    '<meta property="og:image:alt" content="The zptah desktop window running an agent session next to the zptah web app on a phone">',
    '<meta name="twitter:card" content="summary_large_image">',
    `<meta name="twitter:title" content="${TITLE}">`,
    `<meta name="twitter:description" content="${OG_DESCRIPTION}">`,
    `<meta name="twitter:image" content="${origin}/landing/og.png">`,
    '<link rel="stylesheet" href="/landing/landing.css">',
    '<script src="/landing/js/boot.js"></script>',
  );
  return lines.join('\n');
}

/* ---------- hero: the Mono playground ---------- */

/** The crew of the hero: mascot, colour, name, line said when clicked. Positions are in CSS (`--x`). */
const CREW = [
  ['frog', '#39c363', 'Scout', 'I triage the tracker so you do not have to.'],
  ['robot', '#4f8cff', 'Reviewer', 'Diff looks good. One nit on line 42.'],
  ['ghost', '#c77dff', 'Chief', 'I keep every Mono on task.'],
  ['crab', '#ff8a5b', 'Builder', 'Tests are green. Shipping it.'],
  ['invader', '#f5c542', 'Fixer', 'Flaky test? Already on it.'],
];

const hero = (link) => `<section class="hero" id="top" aria-labelledby="hero-title">
<div class="glow g1" aria-hidden="true"></div><div class="glow g2" aria-hidden="true"></div><div class="grid-bg" aria-hidden="true"></div>
<div class="wrap hero-in">
<p class="tag"><span class="dot" aria-hidden="true"></span>Open source · MIT · Desktop, web and cloud</p>
<h1 id="hero-title">Your coding agents.<br><span class="grad">Every screen.</span></h1>
<p class="sub">zptah runs Claude Code, Codex, Cursor and 8 more agents side by side, gives you <b>Monos</b> that pick up work on their own, and follows you to your phone, the cloud and your remote hosts.</p>
<div class="cta"><a class="btn pri" href="#install">${hic('download')}Download zptah</a><a class="btn ghost" href="#demo">${ic('sparkles')}Try the live demo</a></div>
${copyBtn('hero-brew')}
</div>
<div class="play" id="play" aria-label="The Monos at work: a playful animation. Click a Mono to say hi." role="group">
<div class="task" id="task" aria-hidden="true"><span class="tk-id">ENG-482</span><span class="tk-t">Webhook retries drop events</span></div>
<div class="tabbar" id="tabbar" aria-hidden="true"><span class="tb"><i class="tl r"></i><i class="tl y"></i><i class="tl g"></i></span><span class="tab2 on">${tile('claude')}Rate-limit API</span><span class="tab2" id="newtab">${tile('codex')}<span class="ntl">ENG-482</span><i class="spin"></i></span></div>
<div class="pr" id="pr" aria-hidden="true">${ic('git-pull-request')}<span><b>PR ready</b> · #214 webhook retries</span></div>
${CREW.map(([m, c, name, line], i) => `<button type="button" class="crew m${i}" data-i="${i}" data-line="${line}" style="--c:${c}" aria-label="${name}, a Mono. Say hi">${mascot(m, c)}<span class="say" aria-hidden="true"></span><span class="nm">${name}</span></button>`).join('')}
<div class="floor" aria-hidden="true"></div>
<p class="sr-only" aria-live="polite" id="play-live"></p>
</div>
</section>`;

/* ---------- where it runs ---------- */
const WHERE = [
  ['monitor', 'macOS, Linux, Windows', 'A native app, not a web view'],
  ['phone', 'Phone and tablet', 'Installable web app, end-to-end encrypted'],
  ['cloud', 'Docker Sandbox and Codespaces', 'Start or move a session to the cloud'],
  ['terminal', 'Remote hosts over SSH', 'Your build box runs the agent'],
];
const where = `<section class="where" aria-label="Where zptah runs"><div class="wrap"><ul class="where-l">${WHERE.map(([i, t, d]) => `<li>${hic(i)}<span><b>${t}</b><em>${d}</em></span></li>`).join('')}</ul></div></section>`;

/* ---------- live demo ---------- */
const DEMO_TABS = [
  ['session', 'A session', 'Type a task in the composer and send it'],
  ['approval', 'Approve a card', 'The agent waits for you: allow the command'],
  ['mono', 'Chat with a Mono', 'Ask Scout to take something off your plate'],
  ['new', 'Start a session', 'Pick an agent and a project, then go'],
];
const demo = `<section class="sec demo-sec" id="demo" aria-labelledby="demo-title"><div class="wrap">
<p class="eyebrow reveal">Live demo</p>
<h2 class="reveal" id="demo-title">Not a screenshot.<br><span class="grad">Go on, give it a task.</span></h2>
<p class="lead reveal">This is the real zptah web app, running in your browser against a scripted desktop. Switch sessions, send a message and watch the tool calls stream in, approve a card, or ask a Mono for help. Nothing leaves this page.</p>
<div class="demo-tabs reveal" role="tablist" aria-label="Demo scenes">${DEMO_TABS.map(([k, t, d], i) => `<button type="button" role="tab" class="dtab${i === 0 ? ' on' : ''}" data-to="${k}" aria-selected="${i === 0}"><b>${t}</b><em>${d}</em></button>`).join('')}</div>
<div class="device reveal" id="device" data-mode="desktop">
<div class="dv-bar"><span class="tb"><i class="tl r"></i><i class="tl y"></i><i class="tl g"></i></span><span class="dv-url">${hic('globe')}zptah.app</span><div class="dv-mode" role="group" aria-label="Screen size"><button type="button" class="on" data-mode="desktop" aria-pressed="true">${hic('monitor')}<span>Desktop</span></button><button type="button" data-mode="phone" aria-pressed="false">${hic('phone')}<span>Phone</span></button></div></div>
<div class="dv-screen" id="dv-screen"><div class="dv-ph" id="dv-ph">${mascot('frog', '#39c363', 'ph-m')}<p>The live demo loads the real web app (about 1 MB).</p><button type="button" class="btn pri" id="dv-load">${ic('sparkles')}Start the live demo</button></div></div>
<div class="callout" aria-hidden="true">${mascot('robot', '#4f8cff', 'co-m')}<span>Not a screenshot.<br>Give it a task!</span></div>
</div>
<p class="demo-note">Scripted demo data: no account, no real desktop, no network. <a href="#install">Get the app</a> to drive your own agents.</p>
</div></section>`;

/* ---------- stories ---------- */
const check = (t) => `<li>${ic('check')}<span>${t}</span></li>`;

const story1 = `<article class="story reveal-grp" id="agents"><div class="st-t">
<p class="eyebrow">01 · Side by side</p><h3>Eleven agents. One window.</h3>
<p>Run the coding agents you already pay for as tabs and splits. zptah drives their CLIs, so there are no tokens to buy from us. Every task gets its own git worktree, and you read the real diff before anything is committed.</p>
<ul class="checks">${check('Tabs and splits: drag a tab to an edge and two agents work at once')}${check('A worktree per task, so sessions never step on each other')}${check('Diff review with file tree, hunks and inline stage')}${check('Inbox: open a Linear, GitHub, GitLab or Jira ticket as a session')}</ul>
</div><div class="st-v"><div class="card prov-card"><div class="prov-grid">${PROV.map((p) => `<span class="pv" title="${p.name}">${tile(p.id)}<em>${p.name}</em></span>`).join('')}</div>
<div class="split"><div class="pane"><div class="ph-h">${tile('claude')}<b>Rate-limit API</b><i class="spin"></i></div><div class="ln w70"></div><div class="ln w50"></div><div class="ln add w80"></div><div class="ln add w60"></div></div><div class="pane"><div class="ph-h">${tile('codex')}<b>ENG-482 retries</b>${ic('check-circle-2', 'ok')}</div><div class="ln w60"></div><div class="ln del w40"></div><div class="ln add w75"></div><div class="ln w50"></div></div></div></div></div></article>`;

const story2 = `<article class="story rev reveal-grp" id="monos"><div class="st-t">
<p class="eyebrow">02 · Monos</p><h3>Monos that work while you don't.</h3>
<p>A Mono is a teammate with a name, a mascot, a memory and a job. Give it a goal and it starts sessions, checks on them and reports back. The Chief keeps the crew in line and asks you before it sends a command.</p>
<ul class="checks">${check('Delegated sessions with goals, followed up until they are done')}${check('Monos message each other; the Chief routes and confirms')}${check('Memory, checkpoints, a task board and recall across chats')}${check('Habits, one-click actions, playbooks and Workflows on a schedule')}</ul>
</div><div class="st-v"><div class="card chat-card" aria-label="A Mono conversation">
<div class="msg"><span class="av">${mascot('ghost', '#c77dff')}</span><div><b>Chief</b><p>Scout, can you take ENG-482? Reviewer is free after.</p></div></div>
<div class="msg"><span class="av">${mascot('frog', '#39c363')}</span><div><b>Scout</b><p>On it. Started a Codex session with the goal <i>retries with backoff, tests green</i>.</p><div class="chip-s">${tile('codex')}<span>Retry failed webhooks</span><i class="spin"></i></div></div></div>
<div class="msg"><span class="av">${mascot('robot', '#4f8cff')}</span><div><b>Reviewer</b><p>Reviewed the diff. One nit, fixed. Ready for you.</p></div></div>
<div class="board"><div><em>To do</em><span>Pricing question</span></div><div><em>Doing</em><span class="hot">ENG-482</span></div><div><em>Done</em><span>Triage 6 issues</span><span>Release notes</span></div></div>
</div></div></article>`;

const story3 = `<article class="story reveal-grp" id="phone"><div class="st-t">
<p class="eyebrow">03 · Your phone is the remote</p><h3>Approve from the couch.</h3>
<p>Pair your phone once with a QR code and it reaches your desktop from anywhere: no shared Wi-Fi, no VPN, no port forwarding. Messages are end-to-end encrypted between your devices; the relay only passes them along.</p>
<ul class="checks">${check('A push when an agent needs you; approve with your passkey')}${check('Read transcripts, send follow-ups, start sessions')}${check('Edit your Monos, run their actions, answer the Chief')}${check('Host health: CPU, memory and the agents running right now')}</ul>
</div><div class="st-v"><div class="phone-mini"><div class="pm-notch"></div>
<div class="push">${ic('shield-alert')}<span><b>Codex needs approval</b><em>Retry failed webhooks · zptah-web</em></span></div>
<div class="apv"><p class="apv-h">Run a shell command?</p><code>pnpm test --filter webhooks</code><div class="apv-b"><span class="b-deny">Deny</span><span class="b-ok">Allow once</span></div><p class="apv-k">${ic('square-lock')}Confirmed with your passkey</p></div>
<div class="health"><span><em>CPU</em><b>34%</b></span><span><em>RAM</em><b>55%</b></span><span><em>Agents</em><b>3 running</b></span></div>
</div></div></article>`;

const TRUST = [
  ['read', 'Read only', 'Reads and navigates. Never clicks, types or changes a page.'],
  ['act', 'Act for me', 'Acts inside the task and asks you only for the risky steps.'],
  ['auto', 'Full auto', 'Approves its own risky steps, except payments, passwords, 2FA and your own open tabs.'],
];
const TARGETS = [
  ['monitor', 'This Mac', 'local'],
  ['cloud', 'Docker Sandbox', 'sandbox'],
  ['cloud', 'GitHub Codespaces', 'codespace'],
  ['terminal', 'build-box', 'SSH'],
];
const story4 = `<article class="story rev reveal-grp" id="cloud"><div class="st-t">
<p class="eyebrow">04 · Browser and cloud</p><h3>Give it a browser. Send it to the cloud.</h3>
<p>Monos browse with Ardia, a real browser you control with trust levels. Structured reads turn a site into clean data instead of screenshots. When a task is heavy, start it in a Docker Sandbox or a Codespace, or on any machine you can reach over SSH.</p>
<ul class="checks">${check('Trust levels per Mono, with blocked and allowed sites')}${check('site_read: structured reads of pages a Mono visits')}${check('Start, stop or move a session between this machine and the cloud')}${check('Remote hosts over SSH, with their own projects and agents')}</ul>
</div><div class="st-v"><div class="card trust-card">
<p class="tc-h">${mascot('frog', '#39c363')}<span><b>Scout</b> in Ardia</span></p>
<div class="seg" role="tablist" aria-label="Browser trust level">${TRUST.map(([k, t], i) => `<button type="button" role="tab" data-k="${k}" class="${i === 1 ? 'on' : ''}" aria-selected="${i === 1}">${t}</button>`).join('')}</div>
<p class="tc-d" id="trust-d" aria-live="polite">${TRUST[1][2]}</p>
<script type="application/json" id="trust-data">${JSON.stringify(Object.fromEntries(TRUST.map(([k, , d]) => [k, d])))}</script>
<div class="targets">${TARGETS.map(([i, t, k], n) => `<div class="tg${n === 1 ? ' on' : ''}">${hic(i)}<b>${t}</b><em>${k}</em><span class="st">${n === 1 ? 'running' : n === 2 ? 'stopped' : 'ready'}</span></div>`).join('')}</div>
</div></div></article>`;

const stories = `<section class="sec" id="stories" aria-labelledby="stories-title"><div class="wrap"><p class="eyebrow reveal">What it does</p><h2 class="reveal" id="stories-title">More than a terminal with tabs.</h2>${story1}${story2}${story3}${story4}</div></section>`;

/* ---------- install ---------- */
const install = (link) => `<section class="sec alt" id="install" aria-labelledby="install-title"><div class="wrap">
<p class="eyebrow reveal">Install</p><h2 class="reveal" id="install-title">Get zptah</h2><p class="lead reveal">Free and MIT licensed. Bring the agent CLIs you already use.</p>
<div class="igrid reveal">
<div class="osw" role="tablist" aria-label="Platform"><button type="button" role="tab" class="os on" data-os="mac" aria-selected="true">${hic('download')}macOS</button><button type="button" role="tab" class="os" data-os="linux" aria-selected="false">${hic('terminal')}Linux</button><button type="button" role="tab" class="os" data-os="win" aria-selected="false">${hic('monitor')}Windows</button><button type="button" role="tab" class="os" data-os="web" aria-selected="false">${hic('globe')}Web app</button></div>
<div class="opanel on" data-os="mac" role="tabpanel"><p>Apple Silicon. Install with Homebrew, or download the zip.</p>${copyBtn()}<a class="dl-row" href="${RELEASES}"><b>zptah.zip</b><em>macOS arm64</em>${hic('download')}</a></div>
<div class="opanel" data-os="linux" role="tabpanel"><p>x86_64. Pick the package your distro uses. The AppImage updates itself.</p><a class="dl-row" href="${RELEASES}"><b>zptah.AppImage</b><em>Any distro</em>${hic('download')}</a><a class="dl-row" href="${RELEASES}"><b>zptah.deb</b><em>Debian, Ubuntu</em>${hic('download')}</a><a class="dl-row" href="${RELEASES}"><b>zptah.rpm</b><em>Fedora, EL 10</em>${hic('download')}</a></div>
<div class="opanel" data-os="win" role="tabpanel"><p>x86_64 installer.</p><a class="dl-row" href="${RELEASES}"><b>zptah-setup.exe</b><em>Windows x64</em>${hic('download')}</a></div>
<div class="opanel" data-os="web" role="tabpanel"><p>Open zptah.app on your phone or any browser, add it to your home screen, and pair it with your desktop using a QR code.</p><a class="dl-row" href="${link.login}"><b>Open the web app</b><em>zptah.app</em>${hic('globe')}</a></div>
</div></div></section>`;

/**
 * The landing page as an HTML string. `target` is `prod` (relative app links), `beta` or `preview` (absolute, noindex).
 * `site` is the origin of the host that serves it (canonical, og:url, og:image): `https://zptah.app` officially.
 */
export function renderPage(target = 'prod', site = SITE) {
  const link = appLinks(target);
  return `<!doctype html>
<html lang="en">
<head>
${head(target, site)}
</head>
<body>
<a class="skip" href="#demo">Skip to the live demo</a>
${sprite()}
<header class="nav-top"><a class="logo" href="#top"><img src="${APP_ICON}" alt="" width="26" height="26"><b>zptah</b></a><nav aria-label="Sections"><a href="#demo">Demo</a><a href="#stories">Features</a><a href="#install">Install</a></nav><a class="gh" href="${REPO}">GitHub</a><div class="auth"><a class="signin" href="${link.login}">Sign in</a><a class="start" href="${link.register}">Get started</a></div></header>
<main>
${hero(link)}
${where}
${demo}
${stories}
${install(link)}
</main>
<footer><div class="wrap fw"><div class="fl"><img src="${APP_ICON}" alt="" width="22" height="22"><b>zptah</b><span>MIT licensed</span></div><div class="fr"><a href="${REPO}">GitHub</a><a href="${RELEASES}">Releases</a><a href="${link.login}">Web app</a><a href="${link.privacy}">Privacy</a></div><p class="cr">zptah grew out of an MIT-licensed open source project. Thank you to its authors, whose work it is built on.</p></div></footer>
<script type="module" src="/landing/js/main.js"></script>
</body>
</html>
`;
}
