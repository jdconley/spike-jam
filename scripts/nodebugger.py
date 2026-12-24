# Debug only: runs the tests without a debugger, so a crash leaves a report.
import re
p = "SpikeJam.xcodeproj/xcshareddata/xcschemes/SpikeJam.xcscheme"
s = open(p).read()
a, b = s.split("<TestAction", 1)
t, c = b.split("</TestAction>", 1)
n = re.sub(r'selectedDebuggerIdentifier = "[^"]*"', 'selectedDebuggerIdentifier = ""', t)
n = re.sub(r'selectedLauncherIdentifier = "[^"]*"', 'selectedLauncherIdentifier = "Xcode.IDEFoundation.Launcher.PosixSpawn"', n)
assert n != t
open(p, "w").write(a + "<TestAction" + n + "</TestAction>" + c)
