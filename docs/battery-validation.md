# Testing an 80% hold on your Mac

Use one charge controller at a time. Start with **Settings → Battery → Monitor only** before enabling the Battery tool. This mode reads battery data without managing charging or MagSafe. Switching from active control first attempts to return control. Fan speed is separate. Leave it on automatic for this trial.

## Establish a baseline

1. Keep Apple Cart open with Battery enabled. Check the shield in Battery or open Settings → Battery. Confirm that the percentage, temperature and power source update when you connect or disconnect power.
2. Compare the system limit with System Settings → Battery. On supported releases, `pmset -g battlimit` can also show a manual limit. Missing output is inconclusive. A saved target alone says nothing about enforcement.
3. Keep **Seven-day history** on. Export a baseline CSV if desired. Turning history off and confirming clears both samples and events. Start a fresh window for the active trial or filter out monitoring rows.

## Test active control under supervision

- Disable other charge managers first. Check the saved limit before leaving Monitor only. For a straightforward trial use 80%, with Top Up, sailing, automatic discharge and schedules inactive. Start below 80% during normal use. No need to force discharge.
- Use **Check now**. On the native route look for **80% · Verified**, then watch charging stop near 80% with AC connected. Verified means a recent system setting matched the plan. Holding also requires a nearby charge reading and no active charging. A single sample cannot prove the hold lasted.
- If the limit changes unexpectedly, investigate before using **Reapply target**. Review any sustained charging above the target. Being above 80% while idle is different from continuing to charge. [Apple describes occasional charges to 100%](https://support.apple.com/en-us/102338). Apple Cart looks for a recent pair of powerd messages after a minute of excess charging. The [state mapping](https://github.com/lingyired/status-trio/blob/main/charge-limit-observations.md) and [powerd signals](https://github.com/AppHouseKitchen/AlDente-Battery_Care_and_Monitoring/issues/1850) are undocumented. Even a matching log is supporting evidence only.
- If using heat protection, confirm a fresh temperature and a ready helper. The initial threshold is 35 °C. The policy avoids starting a heat cut at or below 20% charge. Check the displayed status during normal use. Never deliberately heat the Mac to test this feature. The setting cannot guarantee a maximum battery temperature.
- Observe unplugging, reconnecting, ordinary sleep and wake, a normal quit and relaunch, and a restart. Check the actual system limit after each transition. Verify charging resumes when expected below the target. Investigate a missing clean stop or a failed restore before leaving the app unattended. A logged restart does not prove recovery. Test crashes and helper interruption with fakes or a supervised test machine.

## Review after a week

The 168-hour clock starts with the first sample and includes gaps. At five-minute intervals a full week has 2,016 possible readings. Sleep, closed apps and sensor failures reduce coverage. Check the events and CSV for missing periods, actual charging and hold samples, peak sampled temperature, overshoot and wake recovery. Five-minute samples can miss brief events. Extend the trial if relevant transitions are missing.

If charging fails to resume, the system setting disagrees, or heat protection is unavailable, switch back to Monitor only and verify the handoff in macOS. Resolve any restore warning before enabling another controller. Use macOS controls or your previous manager until the behavior is understood. These observations cannot establish long-term battery wear or equivalence to another product.
