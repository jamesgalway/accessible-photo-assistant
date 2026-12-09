import json,subprocess
data=json.loads(subprocess.check_output(['xcrun','simctl','list','devices','available','--json']).decode('utf-8'))['devices']
items=sorted(data.items(),key=lambda item:('iOS-18-5' in item[0],item[0]),reverse=True)
for runtime,devices in items:
    if 'iOS' not in runtime:continue
    for device in devices:
        if device.get('isAvailable') and device['name'].startswith('iPhone'):
            print(device['udid']);raise SystemExit(0)
raise SystemExit('No available iPhone simulator')
