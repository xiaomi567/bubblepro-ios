import os, re
p = 'ios/Podfile'
if not os.path.isfile(p):
    print('无 Podfile，跳过')
    raise SystemExit(0)
s = open(p, encoding='utf-8').read()
s = re.sub(r"\n[ \t]*target 'RunnerTests' do.*?\n[ \t]*end[ \t]*\n", "\n", s, flags=re.S)
# 统一部署目标到 15.0（Flutter 3.50 / 插件最低要求）
s = re.sub(r"^[ \t]*#?[ \t]*platform :ios[^\n]*$", "platform :ios, '15.0'", s, flags=re.M)
if 'platform :ios' not in s:
    s = s.replace("target 'Runner' do", "platform :ios, '15.0'\ntarget 'Runner' do", 1)
open(p, 'w', encoding='utf-8').write(s)
print('Podfile 已规范化：移除 RunnerTests，platform :ios 15.0')
