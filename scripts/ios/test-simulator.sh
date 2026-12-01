#!/usr/bin/env bash
set -euo pipefail
source scripts/ios/test-selection.sh
mkdir -p artifacts/ios
test_plan_options=(-project apps/ios/Drivy.xcodeproj -scheme Drivy)
if [[ "$relay_required" == 1 ]]; then
  source scripts/ios/relay-qualification.sh
  relay_start
  {
    node --version
    postgres --version
    openssl version
  } > artifacts/ios/relay-environment.txt
  relay_plan=$(python3 scripts/ios/configure-relay-tests.py artifacts/ios/DerivedData/Build/Products "$relay_url")
  test_plan_options=(-xctestrun "$relay_plan")
fi
if [[ "$ui_compact_iphone" == 1 ]]; then
  runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json,sys
runtimes=[r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-" in r["identifier"]]
if not runtimes: raise SystemExit("Aucun runtime iOS disponible pour l’iPhone SE")
print(max(runtimes, key=lambda r: tuple(map(int, r["version"].split("."))))["identifier"])
')
  device_type=com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation
  device_id=$(xcrun simctl create 'iPhone SE (3rd generation)' "$device_type" "$runtime")
  trap 'xcrun simctl delete "$device_id"' EXIT
else
  device_id=$(xcrun simctl list devices available -j | python3 -c '
import json,pathlib,sys
devices=json.load(sys.stdin)["devices"]
candidates=[d for runtime,items in devices.items() if "iOS" in runtime for d in items if d.get("isAvailable") and d["name"].startswith("iPhone")]
if not candidates: raise SystemExit("Aucun simulateur iPhone disponible")
selected=candidates[0]
pathlib.Path("artifacts/ios/test-device-iPhone.json").write_text(json.dumps(dict(deviceFamily="iPhone", simulatorName=selected["name"])) + "\n", encoding="utf-8")
print(selected["udid"])
')
fi
if [[ "$ui_compact_iphone" == 1 ]]; then
  printf '%s\n' '{"deviceFamily":"iPhone","simulatorName":"iPhone SE (3rd generation)"}' > artifacts/ios/test-device-iPhone.json
fi
boot_started=$SECONDS
xcrun simctl boot "$device_id" || true
xcrun simctl bootstatus "$device_id" -b
if [[ "$relay_required" == 1 ]]; then
  relay_mark phone_boot_seconds "$((SECONDS - boot_started))"
  relay_trust_simulator "$device_id"
  relay_mark phone_suite_scope "${DRIVY_IOS_UNIT_TEST_SCOPE:-default}"
  relay_probe phone_before_xcodebuild
fi
phone_status=0
xcodebuild test-without-building \
  "${test_plan_options[@]}" \
  -destination "platform=iOS Simulator,id=$device_id" \
  -skip-testing:DrivyUITests/VisualOrientationTests \
  ${test_options[@]+"${test_options[@]}"} \
  -parallel-testing-enabled NO \
  -derivedDataPath artifacts/ios/DerivedData \
  -resultBundlePath artifacts/ios/Tests.xcresult \
  2>&1 | tee artifacts/ios/simulator-test.log || phone_status=$?
if [[ "$relay_required" == 1 ]]; then
  relay_mark phone_xcodebuild_status "$phone_status"
  if (( phone_status != 0 )); then relay_probe phone_after_failure; fi
fi
# Métier seul, ou suite UI ciblée sans demande d'iPad : l'iPhone suffit, sans captures de contrôle ni second simulateur.
if [[ "$run_ipad" != 1 ]]; then exit "$phone_status"; fi
observation_server_state=
case " $ui_test_suite " in
  *' SchoolObservationPreferencesUITests '*|*' SchoolObservationPreferencesUITests/testAccountPreferencesReadOnAnotherDevice '*) observation_handoff=1 ;;
  *) observation_handoff=$full_campaign ;;
esac
if [[ "$observation_handoff" == 1 ]]; then
  if phone_container=$(xcrun simctl get_app_container "$device_id" ch.drivy.qualification data); then
    observation_server_state="$phone_container/Library/Application Support/r08-server-preferences.json"
  else
    echo 'Conteneur iPhone introuvable pour le transfert du serveur synthétique.' >&2
    if (( phone_status == 0 )); then phone_status=1; fi
  fi
fi
xcrun simctl launch "$device_id" ch.drivy.qualification || true
sleep 2
xcrun simctl io "$device_id" screenshot artifacts/ios/iphone-light.png || true
xcrun simctl ui "$device_id" appearance dark
sleep 1
xcrun simctl io "$device_id" screenshot artifacts/ios/iphone-dark.png || true
ipad_id=$(xcrun simctl list devices available -j | python3 -c '
import json,pathlib,re,sys
devices=json.load(sys.stdin)["devices"]
candidates=[d for runtime,items in devices.items() if "iOS" in runtime for d in items if d.get("isAvailable") and d["name"].startswith("iPad")]
groups = [[d for d in candidates if re.search(r"^iPad Air 11-inch", d["name"])],
          [d for d in candidates if re.search(r"^iPad Pro 11-inch", d["name"])]]
candidates = next((group for group in groups if group), [])
if not candidates: raise SystemExit("Aucun iPad Air 11 ou Pro 11 disponible pour la campagne native ; aucun repli sur 13 pouces.")
selected = candidates[0]
pathlib.Path("artifacts/ios/test-device-iPad.json").write_text(json.dumps(dict(deviceFamily="iPad", simulatorName=selected["name"]), ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
print(selected["udid"])
')
xcrun simctl shutdown "$device_id"
boot_started=$SECONDS
xcrun simctl boot "$ipad_id" || true
xcrun simctl bootstatus "$ipad_id" -b
if [[ -f "$observation_server_state" ]]; then
  # Une seule pièce du serveur synthétique passe d’un simulateur à l’autre. Aucun cache ni état d’identité.
  xcrun simctl install "$ipad_id" artifacts/ios/DerivedData/Build/Products/Debug-iphonesimulator/Drivy.app
  ipad_container=$(xcrun simctl get_app_container "$ipad_id" ch.drivy.qualification data)
  fixture_directory="$ipad_container/Library/Application Support"
  mkdir -p "$fixture_directory"
  cp "$observation_server_state" "$fixture_directory/"
fi
if [[ "$relay_required" == 1 ]]; then
  relay_mark ipad_boot_seconds "$((SECONDS - boot_started))"
  relay_reset_fixture
  relay_trust_simulator "$ipad_id"
  relay_probe ipad_before_xcodebuild
fi
ipad_status=0
ipad_test_options=(-only-testing:DrivyUITests -only-testing:DrivyTests/SchoolPresentationTests)
if [[ "$relay_required" == 1 ]]; then ipad_test_options+=(-only-testing:DrivyTests/MatrixMessagingRelayIntegrationTests); fi
if [[ -n "$ui_test_suite" ]]; then ipad_test_options=("${ui_test_options[@]}"); fi
xcodebuild test-without-building \
  "${test_plan_options[@]}" \
  -destination "platform=iOS Simulator,id=$ipad_id" \
  -skip-testing:DrivyUITests/VisualOrientationTests \
  "${ipad_test_options[@]}" -parallel-testing-enabled NO \
  -derivedDataPath artifacts/ios/DerivedData \
  -resultBundlePath artifacts/ios/iPadTests.xcresult \
  2>&1 | tee artifacts/ios/ipad-test.log || ipad_status=$?
if [[ "$relay_required" == 1 ]]; then
  relay_mark ipad_xcodebuild_status "$ipad_status"
  if (( ipad_status != 0 )); then relay_probe ipad_after_failure; fi
fi
xcrun simctl launch "$ipad_id" ch.drivy.qualification || true
sleep 2
xcrun simctl io "$ipad_id" screenshot artifacts/ios/ipad-light.png || true
if (( phone_status != 0 || ipad_status != 0 )); then
  echo "Échec des essais natifs : iPhone=$phone_status iPad=$ipad_status"
  exit 1
fi
