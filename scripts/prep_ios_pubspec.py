p = 'pubspec.yaml'
s = open(p, encoding='utf-8').read()
s = s.replace('  android_file_picker: 2.1.6', '  # android_file_picker override disabled for iOS build')
open(p, 'w', encoding='utf-8').write(s)
print('已移除安卓专属 android_file_picker 覆盖')
