"""Run the public device assertions inside the system Safari browser."""
import json
import platform
from pathlib import Path
from selenium import webdriver
from selenium.webdriver.common.by import By
from selenium.webdriver.support.ui import WebDriverWait

script = Path("qa/device/web-checks.js").read_text(encoding="utf-8")
out = Path("safari-evidence")
out.mkdir(exist_ok=True)
pages = {"clock": "https://clock.aeliasz.com/", "shop": "https://foldtime.aeliasz.com/",
         "framed": "https://modus.aeliasz.com/?demo=framed",
         "background": "https://modus.aeliasz.com/?demo=background"}
driver = webdriver.Safari()
try:
    result = {"architecture": platform.machine(), "os": platform.mac_ver()[0],
              "safari": driver.capabilities["browserVersion"], "pages": {}}
    for name, url in pages.items():
        driver.get(url)
        driver.execute_script(script)
        observed = WebDriverWait(driver, 60).until(lambda d: d.execute_script("return window.deviceCheck || null"))
        result["pages"][name] = observed
        print(name, json.dumps(observed), flush=True)
        assert observed["ok"], observed
        if name in ("framed", "background"):
            driver.find_element(By.XPATH, "//button[normalize-space()='Research']").click()
            assert driver.find_element(By.ID, "demo-name").text == "Research"
        driver.save_screenshot(str(out / (name + ".png")))
    print("PASS", result["os"], result["architecture"], result["safari"])
    (out / "result.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
finally:
    driver.quit()