"""Adds the UI test target to project.yml for test runs only, so release builds never include tests."""
APP, TESTS, BUNDLE = "Blend", "BlendUITests", "com.rgk582.blend.uitests"
s = open("project.yml").read()
assert "    scheme: {}\n" in s, "scheme line missing from project.yml"
s = s.replace("    scheme: {}\n", f"    scheme:\n      testTargets: [{TESTS}]\n", 1)
s += f"""  {TESTS}:
    type: bundle.ui-testing
    platform: iOS
    sources:
      - path: ci/UITests
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: {BUNDLE}
        TEST_TARGET_NAME: {APP}
        GENERATE_INFOPLIST_FILE: YES
    dependencies:
      - target: {APP}
"""
open("project.yml", "w").write(s)
