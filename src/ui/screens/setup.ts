const $ = (id: string) => document.getElementById(id)!;
const steps = [...document.querySelectorAll<HTMLElement>('#steps li')];

const mark = (stage: string, cls: string) => {
  const el = steps.find(s => s.dataset.s === stage);
  if (el) el.className = cls;
};

const percent = (p: number) => { $('fill').style.width = `${p}%`; };

window.setup.onProgress((p: any) => {
  mark(p.stage, 'ok');
  $('msg').textContent = p.message ?? '';
  if (typeof p.percent === 'number') percent(p.percent);
});

window.setup.onReboot(() => {
  $('title').textContent = 'Windows needs a restart';
  $('sub').textContent = 'Setup continues automatically after the restart.';
  $('go').textContent = 'Restart now';
  $('go').classList.remove('hid');
  $('go').dataset.mode = 'reboot';
  $('fail').classList.add('hid');
  $('details').value = '';
  percent(30);
});

window.setup.onResume((stage: string, reboots: number) => {
  if (reboots > 2) {
    $('msg').textContent = 'Restarted more than twice — try again, and if it repeats run the installer as administrator.';
    $('retry').classList.remove('hid');
    return;
  }
  const at = steps.findIndex(s => s.dataset.s === stage);
  steps.forEach((s, i) => { if (i < at) s.className = 'ok'; });
  $('title').textContent = 'Picking up where setup stopped';
  $('go').classList.remove('hid');
});

window.setup.onError((message: string, stage: string, detail: string) => {
  mark(stage, 'bad');
  $('msg').textContent = message;
  $('fail').classList.remove('hid');
  $('details').value = `${stage}\n${detail}`;
  $('retry').classList.remove('hid');
  $('retry').dataset.stage = stage;
});

window.setup.onFailed((f: any) => {
  mark(f.stage, 'bad');
  $('title').textContent = 'Setup could not finish';
  $('msg').textContent = f.message;
  $('details').value = `${f.stage}\n${f.detail}\n\n${f.next}`;
  $('fail').classList.remove('hid');
  $('retry').classList.remove('hid');
});

$('go').onclick = () => {
  if ($('go').dataset.mode === 'reboot') return window.setup.reboot();
  $('go').classList.add('hid');
  steps.forEach((el) => { el.className = ''; });
  void window.setup.start();
};
$('retry').onclick = () => { $('retry').classList.add('hid'); $('fail').classList.add('hid'); void window.setup.start(); };
$('quit').onclick = () => window.setup.finish();
$('diag').onclick = () => window.setup.diagnostics();
$('copy').onclick = () => window.setup.copyDetails($('details').value);
$('uninst').onclick = () => window.setup.uninstall();
