#!/usr/bin/env python3
"""計算と保存のテストを、Linux の Swift 5.9.2 で動かす（クラウド用。全部で1分以内）。

使い方: python3 Tools/check/linux-xctest.py <展開したswift:5.9.2-jammyの場所> [組...] [--parse]

  offline / history / applock / guidance  mac-xctest.sh と同じ組。ファイルの一覧もそこから読む
  store    FirestoreService（メモリ上の経路）、通知の内容、画面の ViewModel
  --parse  Swift の全ファイルの文法だけを調べる（SwiftUI と Screen Time は、Linux では型を調べられない）

Firestore・Combine・通知は linux-stubs/ の代役を使う。Mac での型の検査と全件テストの代わりにはならない。
"""
import concurrent.futures as cf, glob, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__)); REPO = os.path.dirname(os.path.dirname(HERE))
args = [a for a in sys.argv[1:] if a != '--parse']
if not args: sys.exit(__doc__)
ROOT = os.path.abspath(args[0]); APP = REPO + '/TimeManager/'

sh = open(HERE + '/mac-xctest.sh').read()
common = re.search(r'COMMON=\((.*?)\)', sh, re.S)[1].split()
groups = {}
for m in re.finditer(r'^  (\w+)\)\n(.*?);;', sh, re.S | re.M):
    field = lambda k: (re.search(k + r'=\((.*?)\)', m[2], re.S) or ['', ''])[1]
    names = [x for x in field('SOURCES').split() if '{' not in x and '"' not in x]
    groups[m[1]] = (field('TESTS').split(), (common if 'COMMON' in field('SOURCES') else []) + names, field('STUBS').split(), ['CommonStub'])

def files(folder, skip=()):
    return [folder + '/' + os.path.basename(p)[:-6] for p in sorted(glob.glob(APP + folder + '/*.swift')) if os.path.basename(p)[:-6] not in skip]
groups['store'] = (
    ['FirestoreServiceScheduleMatchingTests', 'HomeViewModelTests', 'PrivateEventRecurrenceTests', 'PrivateEventTests', 'RangeTimelineViewModelTests',
     'SavedScheduleOccurrenceTests', 'SavedScheduleRegressionTests', 'ScheduleFormOperationTests', 'ScheduleNotificationTests', 'GardenViewModelTests',
     'RecordTests', 'ScheduleTests', 'PromiseStoreTests', 'PromiseLockServiceTests'],
    files('Models', ('LiveActivityRecordIntents', 'ScheduledLockSettings', 'ScreenTimeSettings', 'TimeManagerActivityAttributes'))
    + files('Utilities') + files('Scenes', ('PicturePath',)) + ['Extensions/Date+TimeManager', 'Resources/MockData', 'Views/Components/OperationResultBanner']
    + files('Services', ('AppForegroundRefresh', 'DevicePromiseLockSystem', 'FirebaseAuthService', 'LiveActivityService', 'ScheduledLockService', 'ScreenTimeService'))
    + files('ViewModels', ('AppLockViewModel', 'AuthViewModel')),
    [], ['CommonStub', 'CombineStub', 'FirebaseStub', 'AppleStub'])

# 線の読み取りは CGPath を作るので、Mac でだけ確かめる
groups['guidance'] = ([t for t in groups['guidance'][0] if t != 'HomeSceneTests'], [s for s in groups['guidance'][1] if s != 'Scenes/PicturePath'], *groups['guidance'][2:])

MISSING = r'^(?:@testable )?import (?:Combine|FirebaseFirestore|FirebaseAuth|CryptoKit|OSLog|UIKit|UserNotifications|WidgetKit|TimeManager|DeviceActivity|FamilyControls|ManagedSettings|CoreGraphics|SwiftUI)\n'
def adapt(text):
    text = text.split('struct OperationAppearance')[0]  # 画面の部品と同じファイルにある、知らせの部分だけを使う
    text = 'import Foundation\n' + re.sub(MISSING, '', text, flags=re.M).replace('import Darwin', 'import Glibc')
    text = text.replace('Bundle.main', 'Bundle(path: "/work/res")!').replace('.autoupdatingCurrent', '.current')
    # 無いファイルを読んだときの誤りの種類が、Mac と違う
    return text.replace('catch let error as CocoaError where error.code == .fileReadNoSuchFile', 'catch where !FileManager.default.fileExists(atPath: file.path)')

def cases(text):
    found = []
    text = re.sub(r'^@MainActor\s*\n(final class|class)', r'\1 @MA', text, flags=re.M)
    for body in re.split(r'(?=^(?:final )?class )', text, flags=re.M)[1:]:
        head = re.match(r'(?:final )?class (@MA )?(\w+)\s*:\s*XCTestCase', body)
        if not head: continue
        lines = []
        for f in re.finditer(r'^    (@MainActor )?func (test\w+)\(\)( async)?( throws)?', body, re.M):
            call = ('try ' if f[4] else '') + ('await ' if f[3] or head[1] or f[1] else '') + f't.{f[2]}()'
            closure = f'{{ (t: {head[2]}) in {{ {call} }} }}'
            lines.append(f'("{f[2]}", ' + (f'asyncTest({closure})' if 'await' in call else closure) + ')')
        found.append('testCase([\n' + ',\n'.join(lines) + '])')
    return found

def swift(folder, command):
    return subprocess.run(['chroot', ROOT, '/bin/bash', '-c', f'cd {folder} && {command}'], capture_output=True, text=True)

def run(name):
    tests, sources, stubs, shims = groups[name]
    w = f'{ROOT}/work/{name}'; shutil.rmtree(w, ignore_errors=True); os.makedirs(w + '/tmp')
    def put(n, text): open(f'{w}/{n}.swift', 'w').write(text)
    all_cases = []
    for t in tests:
        path = f'{REPO}/TimeManagerTests/{t}.swift'
        text = adapt(open(path).read())
        if name == 'applock': text = text.split('/// サービスを通して、監視の登録')[0]
        put(t, text); all_cases += cases(text)
    for s in dict.fromkeys(sources): put(os.path.basename(s), adapt(open(APP + s + '.swift').read()))
    for s in stubs: put(s, adapt(open(f'{HERE}/stubs/{s}.swift').read()))
    for s in shims: put(s, open(f'{HERE}/linux-stubs/{s}.swift').read())
    # 止まった場所が分かるよう、出力をためない
    put('main', 'import XCTest\nsetvbuf(stdout, nil, _IONBF, 0)\nXCTMain([\n' + ',\n'.join(all_cases) + '\n])\n')
    # 最適化なしの Linux 版では、async の関数が途中で消えて待ち続けることがある（5.9.2で確認）
    built = swift(f'/work/{name}', f'swiftc -O -enable-testing -j {os.cpu_count()} -swift-version 5 -D DEBUG -module-name TimeManager *.swift -o t')
    if built.returncode:
        return name, 1, 'ビルド失敗', sorted({l for l in (built.stdout + built.stderr).splitlines() if 'error:' in l})
    # クラスごとに別のプロセスで並べて動かす。待ち続けるテストは20秒で止め、名前を出す
    classes = [re.search(r'\(t: (\w+)\)', block)[1] for block in all_cases]
    def one(c):
        r = swift(f'/work/{name}', f'mkdir -p tmp/{c} && TMPDIR=/work/{name}/tmp/{c} TZ=Asia/Tokyo LANG=ja_JP.UTF-8 timeout 20 ./t TimeManager.{c}')
        text = r.stdout + r.stderr; done = re.findall(r'Executed (\d+) tests?, with (\d+) failure', text)
        errors = sorted({l for l in text.splitlines() if 'error:' in l or 'Fatal' in l})
        if r.returncode in (0, 1) and done: return int(done[-1][0]), int(done[-1][1]), errors
        last = re.findall(r"Test Case '([^']+)' started", text)
        return 0, 1, errors + [f'{c}: 終了コード{r.returncode}で中断（{last[-1] if last else "開始前"}）']
    with cf.ThreadPoolExecutor(os.cpu_count()) as pool: results = list(pool.map(one, classes))
    count, bad = sum(r[0] for r in results), sum(r[1] for r in results)
    return name, int(bad > 0 or count == 0), f'{count}件、失敗{bad}', [e for r in results for e in r[2]]

if not os.path.exists(ROOT + '/proc/self'): sys.exit(f'先に mount -t proc proc {ROOT}/proc を打つ')
os.makedirs(ROOT + '/work/res', exist_ok=True)
shutil.copy(APP + 'Resources/JapaneseHolidays.csv', ROOT + '/work/res/')
if '--parse' in sys.argv:
    w = ROOT + '/work/parse'; shutil.rmtree(w, ignore_errors=True); os.makedirs(w); n = 0
    for folder in ('TimeManager', 'TimeManagerWidget', 'TimeManagerScreenTimeMonitor', 'TimeManagerActivityReport', 'TimeManagerTests'):
        for p in glob.glob(f'{REPO}/{folder}/**/*.swift', recursive=True):
            shutil.copy(p, f'{w}/{os.path.relpath(p, REPO).replace("/", "__")}'); n += 1
    r = swift('/work/parse', 'swiftc -frontend -parse *.swift')
    print(f'[parse] {n}ファイル ' + ('文法の誤りなし' if r.returncode == 0 else '誤りあり\n' + r.stderr[:3000])); sys.exit(r.returncode)
failed = 0
with cf.ThreadPoolExecutor(2) as pool:
    for name, code, summary, errors in pool.map(run, args[1:] or groups):
        print(f'[{name}] {summary}'); print('\n'.join(errors[:40])[:6000], end='\n' if errors else ''); failed |= code != 0
sys.exit(failed)
