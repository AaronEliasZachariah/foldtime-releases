"""Run WCAG A and AA rule checks on the deployed sites and the visible clock settings."""
import json
import os
from pathlib import Path
from playwright.sync_api import expect, sync_playwright

axe = Path(os.environ["RUNNER_TEMP"]) / "axe-deps/node_modules/axe-core/axe.min.js"
states = {}


def audit(page, name):
    page.add_script_tag(path=axe)
    result = page.evaluate("""async () => {
      const result = await axe.run(document, {runOnly: {type: 'tag',
        values: ['wcag2a','wcag2aa','wcag21a','wcag21aa','wcag22aa']}});
      return {passed: result.passes.length, manual: result.incomplete.map(rule => rule.id),
        violations: result.violations.map(rule => ({id: rule.id, impact: rule.impact,
            nodes: rule.nodes.map(node => ({target: node.target, message: node.failureSummary}))}))};
    }""")
    states[name] = result
    print(name, json.dumps(result), flush=True)


with sync_playwright() as pw:
    browser = pw.chromium.launch()
    try:
        page = browser.new_page(viewport={"width": 1280, "height": 800}, reduced_motion="reduce")
        page.goto("https://clock.aeliasz.com/")
        expect(page.locator("html")).to_have_attribute("data-controls", "hidden")
        audit(page, "Cinematic countdown")
        page.keyboard.press(",")
        expect(page.locator("#settings")).to_be_visible()
        audit(page, "Session settings")
        page.locator("#tab-clock").click()
        audit(page, "Clock settings")
        page.locator("input[name=clockFace][value=wall]").check()
        page.locator("input[name=clockBackdrop][value=weather]").check()
        audit(page, "Wall clock and weather settings")
        page.locator("#cancel-settings").click()
        page.goto("https://foldtime.aeliasz.com/")
        audit(page, "Foldtime Studio Kit")
        for mode in ("framed", "background"):
            page.goto("https://modus.aeliasz.com/?demo=" + mode)
            page.get_by_role("button", name="Research", exact=True).click()
            audit(page, "Modus " + mode)
        page.goto("https://clock.aeliasz.com/windows/")
        audit(page, "Windows installer selection")
        Path("accessibility.json").write_text(json.dumps(states, indent=2), encoding="utf-8")
        assert all(not s["violations"] for s in states.values()), "See the rule and affected element in accessibility.json"
    finally:
        browser.close()