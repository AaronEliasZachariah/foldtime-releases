"""Exercise the three published sites using real browser input and inspect screenshots."""
from collections import Counter
import json
import os
import time
from pathlib import Path

from PIL import Image, ImageChops
from playwright.sync_api import expect, sync_playwright

out = Path("render-results")
out.mkdir(exist_ok=True)


def frame(page, name):
    path = out / (name + ".png")
    page.screenshot(path=path, animations="disabled")
    with Image.open(path) as source:
        return source.convert("RGB")


def clock(page):
    page.goto("https://clock.aeliasz.com/")
    expect(page.locator("html")).to_have_attribute("data-controls", "hidden")
    page.mouse.move(34, 70)
    page.mouse.move(36, 81)
    page.locator("#play").click()
    page.locator("#open-settings").click()
    page.locator("#tab-clock").click()
    page.locator("input[name=palette][value=cyan]").check()
    page.locator("#save-settings").click()
    page.reload()
    expect(page.locator("html")).to_have_attribute("data-controls", "hidden")
    image = frame(page, "clock-cyan")
    colours = Counter(image.getdata())
    pixels = image.width * image.height
    cyan = sum(count for (r, g, b), count in colours.items() if r < 125 and g > 185 and b > 210)
    black = sum(count for (r, g, b), count in colours.items() if max(r, g, b) < 18)
    assert cyan > pixels * .005 and black > pixels * .5, (cyan, black, pixels)
    print("Camera clock pixels:", {"cyan": cyan, "nearBlack": black, "total": pixels})


def shop(page):
    page.goto("https://foldtime.aeliasz.com/")
    for scene in ("elapsed", "wall", "stack"):
        radio = page.locator('input[name=scene][value=' + scene + ']')
        radio.focus()
        radio.press("Space")
        expect(page.locator("#frame")).to_have_attribute("data-scene", scene)
    minutes = page.locator("#major")
    reading = "() => +document.querySelector('#major').textContent * 60 + +document.querySelector('#minor').textContent"
    before = page.evaluate(reading)
    started = time.monotonic()
    minutes.click()
    difference = page.evaluate(reading) - before
    duration = time.monotonic() - started
    assert 59 - duration <= difference <= 60, (before, difference, duration)
    frame(page, "foldtime-shop")


def modus(page):
    page.goto("https://modus.aeliasz.com/?demo=framed")
    page.get_by_role("button", name="Research", exact=True).click()
    expect(page.locator("#demo-name")).to_have_text("Research")
    framed = frame(page, "modus-framed")
    page.locator("#demo-view").select_option("background")
    expect(page.locator(".hero")).to_have_attribute("data-view", "background")
    expect(page.locator("#demo-name")).to_have_text("Research")
    background = frame(page, "modus-background")
    diff = ImageChops.difference(framed, background).convert("L")
    changed = sum(diff.histogram()[16:])
    assert changed > framed.width * framed.height * .04, changed
    print("Changed pixels between the two demo views:", changed)
    for value in ("graphite", "amber", "slate"):
        page.locator("#backdrop").select_option(value)
        expect(page.locator(".stage")).to_have_attribute("data-backdrop", value)
    page.emulate_media(reduced_motion="reduce")
    expect(page.locator(".win").first).to_have_css("transition-duration", "0s")


with sync_playwright() as pw:
    mode = os.environ["RENDER_MODE"]
    if mode == "firefox":
        browser = pw.firefox.launch()
    else:
        flags = {"default": [], "cpu": ["--disable-gpu"],
                 "swiftshader": ["--use-angle=swiftshader", "--enable-unsafe-swiftshader"]}
        browser = pw.chromium.launch(channel="msedge", args=flags[mode])
    try:
        page = browser.new_page(viewport={"width": 1366, "height": 820},
                                device_scale_factor=1.5 if mode == "cpu" else 1)
        errors = []
        page.on("pageerror", lambda error: errors.append(str(error)))
        clock(page)
        renderer = page.evaluate("""() => {
          const ctx = document.createElement('canvas').getContext('webgl');
          if (!ctx) return {available: false};
          const ext = ctx.getExtension('WEBGL_debug_renderer_info');
          return {available: true, renderer: ctx.getParameter(ext ? ext.UNMASKED_RENDERER_WEBGL : ctx.RENDERER)};
        }""")
        shop(page)
        modus(page)
        assert not errors, errors
        result = {"passed": True, "browser": browser.version, "configuration": mode, "webgl": renderer,
                  "deviceScaleFactor": page.evaluate("devicePixelRatio")}
        print(json.dumps(result))
        (out / "result.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
    finally:
        browser.close()