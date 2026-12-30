# Demo accessibility review

REQ-0009 and REQ-0013 apply to the opt-in browser demo. The technical checks cover selected [WCAG 2.2 A and AA criteria](https://www.w3.org/TR/WCAG22/) and the [combobox interaction pattern](https://www.w3.org/WAI/ARIA/apg/patterns/combobox/). Human acceptance remains open. No conformance claim follows from automation.

## Reproduce the technical checks

From an x86-64 Linux checkout with Nix flakes and a working Chromium sandbox, run `bash acceptance/check-browser.sh`. The runner checks namespace and seccomp isolation, then exercises synthetic fixtures only. Its integrity-pinned [axe-core](https://github.com/dequelabs/axe-core) 4.14.1 input (MPL-2.0) stays outside the application and runtime closure.

On 30 December 2026, sandboxed Chromium 152 and Playwright 1.59.1 passed keyboard, simulated touch scrolling and selection, cancellation, retry, loading, error and result checks. Ten axe scans reported no automated violations. In three states axe requested a contrast review of the decorative arrow. An additional check compared its rendered foreground with the button background and passed 4.5 to 1.

| Observation at the integrated baseline | Correction and regression check |
| --- | --- |
| A failed retry sent keyboard focus to the document body. Failed suggestions stayed open as an empty list and the arrow key could not retry. | Preserve retry focus, suppress duplicate requests and expose only populated listboxes as expanded. Verify selection and polite status regions in Chromium’s accessibility tree. |
| A 320 CSS pixel page grew to 531 pixels after choosing a long alias. Keyboard users could miss an ID below the list edge. | Wrap long text and support Page Up and Page Down within a tall suggestion. Check a 320 × 256 viewport, doubled text, expanded spacing and minimum 24 × 24 pointer targets. |
| The enabled input border measured 2.95 to 1 against white. Forced colors removed the active option’s shadow. | The border now measures 3.79 to 1. Check placeholder, focus ring and selected text contrast and the forced-colors outline. |

## Human acceptance

Allow about 20 minutes after installation. A human reviewer needs a keyboard, a screen reader and a touch device. Use a touchscreen workstation or an approved private tunnel. Keep the listener on loopback. From a clean candidate checkout without SwissAddress environment overrides, run these commands in Bash.

```bash
umask 077
demo=$(mktemp -d)
app=$(nix build --no-update-lock-file --no-link --print-out-paths .#swiss-address-sqlite)/bin/swiss-address
digest=$(nix shell --no-update-lock-file --inputs-from . nixpkgs#python3 -c python3 -B acceptance/db2_fixture.py --write "$demo/fixture.zip")
printf 'backend = "sqlite"\nsqlite_path = "%s/demo.db"\n' "$demo" > "$demo/demo.toml"
"$app" migrate --config "$demo/demo.toml"
"$app" import --config "$demo/demo.toml" --archive "$demo/fixture.zip" --expected-sha256 "$digest"
"$app" serve --config "$demo/demo.toml" --listen 127.0.0.1:0 --demo
```

Expect 41 synthetic records. Open the printed loopback address over HTTP. The fixture generator requires no IBM software.

1. With speech enabled, Tab through Reset to the locality. Type `2500`. Expect Biel Bienne. Tab to Street, browse with arrows, close with Escape, reopen and select École Straße. Confirm visible focus and spoken labels, expansion and choices.
2. Tab to House number and type `10`. Verify that the two choices are distinguishable by IDs 1 and 4. Select 4 and Tab past the unnumbered action to Validate. Confirm spoken success and Directory ID 4. Return to Find unnumbered addresses and verify ID 3.
3. Reset and enter `2501`. Expect no matches and no stale results. Set the test tab offline in developer tools, reset, then retry while offline. Check the error and retained Retry focus. Restore connectivity and retry. Focus should return to locality.
4. Repeat at 200% and 400% browser zoom from a 1280-pixel window. Check for lost content, obscured focus and sideways page scrolling. On a real touchscreen choose Überbauung under `2500`, scroll through numbers, tap a choice and validate. Confirm zoom and scrolling remain usable.

Stop the test service with Ctrl+C. Record the exact commit, browser, OS, screen reader and touch hardware, date, observations and failures. A named reviewer must explicitly accept or reject keyboard, speech, zoom and physical touch behavior. Automation cannot establish what a person hears or whether the controls are usable on their device.
