import os, re
p = 'ios/Podfile'
if not os.path.isfile(p):
    print('无 Podfile，跳过')
    raise SystemExit(0)
s = open(p, encoding='utf-8').read()
s2 = re.sub(r"\n[ \t]*target 'RunnerTests' do.*?\n[ \t]*end[ \t]*\n", "\n", s, flags=re.S)
if 'platform :ios' not in s2:
    s2 = s2.replace("target 'Runner' do", "platform :ios, '13.0'\ntarget 'Runner' do", 1)
open(p, 'w', encoding='utf-8').write(s2)
print('Podfile 已规范化（移除 RunnerTests）')
