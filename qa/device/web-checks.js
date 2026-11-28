(() => {
  const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
  const passed = [];
  function check(condition, label) {
    if (!condition) throw new Error(label);
    passed.push(label);
  }
  const element = selector => {
    const node = document.querySelector(selector);
    if (!node) throw new Error('Missing ' + selector);
    return node;
  };
  const click = selector => element(selector).click();
  const choose = (selector, value) => {
    const select = element(selector);
    select.value = value;
    select.dispatchEvent(new Event('change', {bubbles: true}));
  };
  async function until(test, label) {
    for (let i = 0; i < 80; i++) {
      if (test()) { check(true, label); return; }
      await sleep(100);
    }
    throw new Error(label);
  }
  async function clock() {
    const second = () => element('[data-unit=seconds]').dataset.value;
    await until(() => /^\d{2}$/.test(second()), 'Countdown digits render');
    const starting = second();
    await until(() => second() !== starting, 'Countdown advances in real time');
    click('#play');
    const stopped = second();
    await sleep(1500);
    check(second() === stopped, 'Pause holds the displayed second');
    click('#open-settings');
    check(element('#settings').open, 'Settings opens');
    click('#tab-clock');
    click('input[name=typeface][value=mono]');
    check(element('#clock').dataset.font === 'mono', 'Typeface previews on the clock');
    click('#showSeconds');
    check(element('[data-unit=seconds]').hidden, 'Seconds panel previews immediately');
    click('#cancel-settings');
    check(!element('#settings').open && !element('[data-unit=seconds]').hidden, 'Cancel restores the timer');
    click('#toggle-clock');
    check(!element('#wall-clock').hidden, '24-hour clock appears');
    click('#toggle-clock');
    check(!element('#clock').hidden && second() === stopped, 'Countdown survives clock switching');
    click('#play');
    await until(() => second() !== stopped, 'Paused timer resumes');
  }
  async function shop() {
    for (const scene of ['elapsed','wall','stack']) {
      click('input[name=scene][value='+scene+']');
      check(element('#frame').dataset.scene === scene, 'Select '+scene);
    }
    const reading = () => Number(element('#major').textContent) * 60 + Number(element('#minor').textContent);
    const before = reading();
    click('#major');
    const difference = reading() - before;
    check(difference >= 59 && difference <= 60, 'Flip the minutes panel');
    check(element('a[href*="/download/windows-arm64"]').href.startsWith('https://clock.aeliasz.com/'), 'Branded Arm64 download link');
  }
  async function modus() {
    await until(() => document.querySelectorAll('#scene-tabs button').length === 3, 'Workflow controls loaded');
    const mode = new URL(location.href).searchParams.get('demo');
    check(element('.hero').dataset.view === mode, 'Requested layout appears');
    for (const name of ['Research','Comms','Deep Work']) {
      [...document.querySelectorAll('#scene-tabs button')].find(b => b.textContent === name).click();
      check(element('#demo-name').textContent === name, 'Switch to '+name);
    }
    for (const backdrop of ['slate','graphite','amber']) {
      choose('#backdrop',backdrop);
      check(element('.stage').dataset.backdrop === backdrop, 'Apply '+backdrop);
    }
    choose('#demo-view',mode === 'framed' ? 'background' : 'framed');
    check(element('.hero').dataset.view !== mode && element('#demo-name').textContent === 'Deep Work', 'Change layout and retain workflow');
    choose('#demo-view',mode);
    check(element('.intro a[href="/download"]').getBoundingClientRect().width > 0, 'Windows download action has a visible layout');
  }
  async function run() {
    const origin = location.origin;
    if (origin === 'https://clock.aeliasz.com') await clock();
    else if (origin === 'https://foldtime.aeliasz.com') await shop();
    else if (origin === 'https://modus.aeliasz.com') await modus();
    else throw new Error('Unexpected public origin');
    check(document.documentElement.scrollWidth <= innerWidth+1,'Fits the device width');
    return {ok:true,passed, viewport:[innerWidth,innerHeight],agent:navigator.userAgent};
  }
  run().then(result => window.deviceCheck = result)
    .catch(error => window.deviceCheck = {ok:false,passed,error:String(error)});
})();
