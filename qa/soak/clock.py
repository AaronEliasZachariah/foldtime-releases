"""Measure the live clock against an independent monotonic clock through a real break cycle."""
import time
from playwright.sync_api import expect, sync_playwright


def configured(browser, mode):
    page = browser.new_page()
    page.goto("https://clock.aeliasz.com/")
    page.keyboard.press(",")
    page.locator("#focusMinutes").fill("1")
    if mode == "schedule":
        for key in ("shortBreakMinutes", "longBreakMinutes"):
            page.locator("#" + key).fill("1")
        page.locator("#longBreakEvery").fill("2")
        page.locator("#autoStart").check()
    elif mode == "zero":
        page.locator("#finishFocusAtZero").check()
    else:
        page.locator("#longBreakEnabled").uncheck()
        page.locator("#shortBreakEnabled").uncheck()
    page.locator("#bell").uncheck()
    page.locator("#save-settings").click()
    expect(page.locator("#settings")).to_be_hidden()
    return page


def snapshot(page):
    return page.evaluate("""() => ({phase: document.querySelector('#phase').value,
      minutes: +document.querySelector('[data-unit=minutes]').dataset.value,
      seconds: +document.querySelector('[data-unit=seconds]').dataset.value})""")


with sync_playwright() as pw:
    browser = pw.chromium.launch()
    try:
        scheduled = configured(browser, "schedule")
        start = time.monotonic()
        first = snapshot(scheduled)
        initial = first["minutes"] * 60 + first["seconds"]
        assert first["phase"] == "focus" and 45 <= initial <= 60, first
        zero = configured(browser, "zero")
        disabled = configured(browser, "disabled")
        session = zero.context.new_cdp_session(zero)
        session.send("Page.setWebLifecycleState", {"state": "frozen"})
        resumed = False
        seen = set()
        samples = 0
        max_error = 0
        while True:
            elapsed = time.monotonic() - start
            elapsed_from_focus_start = 60 - initial + elapsed
            cycle = int(elapsed_from_focus_start // 60)
            position = elapsed_from_focus_start % 60
            if not resumed and elapsed > 72:
                session.send("Page.setWebLifecycleState", {"state": "active"})
                zero.bring_to_front()
                for page in (zero, disabled):
                    expect(page.locator("[data-unit=minutes]")).to_have_attribute("data-value", "00")
                    expect(page.locator("[data-unit=seconds]")).to_have_attribute("data-value", "00")
                    page.reload()
                    expect(page.locator("[data-unit=seconds]")).to_have_attribute("data-value", "00")
                resumed = True
            if 4 < position < 55:
                now = snapshot(scheduled)
                expected_phase = ("focus", "shortBreak", "focus", "longBreak")[cycle % 4]
                assert now["phase"] == expected_phase, (elapsed, expected_phase, now)
                error = abs((60 - position) - (now["minutes"] * 60 + now["seconds"]))
                assert error < 3, (elapsed, error, now)
                max_error = max(max_error, error)
                if cycle not in seen:
                    print(f"{elapsed:.1f}s: {now}", flush=True)
                seen.add(cycle)
                samples += 1
            if elapsed_from_focus_start >= 250:
                break
            scheduled.wait_for_timeout(4000)
        assert seen == {0, 1, 2, 3, 4} and resumed, seen
        for page in (zero, disabled):
            assert snapshot(page) == {"phase":"focus", "minutes":0, "seconds":0}
        zero.keyboard.press("Space")
        expect(zero.locator("[data-unit=seconds]")).not_to_have_attribute("data-value", "00", timeout=4000)
        print(f"PASS {samples} real-time samples, largest displayed-time error {max_error:.2f}s; "
              "focus, short break, focus, long break, focus; both stop rules held zero across reload")
    finally:
        browser.close()