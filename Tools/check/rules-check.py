"""予定・記録の書込みを、手元の Firestore エミュレータと今の firestore.rules で確かめる（1分以内）。

使い方: python3 Tools/check/rules-check.py
架空の利用者だけを使い、本番の Firestore にはつながない。全件合格なら終了コード0。
Java とエミュレータは DerivedData に残っているものを使う。別の場所のものは TM_JAVA と TM_EMULATOR_JAR で指定する。
書込みの形を変えたら、main() の一覧に、通るはずの形と断られるはずの形を足す。
"""
import base64, http.client, json, os, pathlib, signal, subprocess, sys, time, uuid

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORK = ROOT / "DerivedData/checks/rules"
SERVER = ROOT / "DerivedData/FR28Device-1215.WGmC1k/server"
JAVA = pathlib.Path(os.environ.get("TM_JAVA") or SERVER / "toolchain/zulu21.50.19-ca-jre21.0.11-macosx_x64/Contents/Home/bin/java")
JAR = pathlib.Path(os.environ.get("TM_EMULATOR_JAR") or SERVER / "cache/emulators/cloud-firestore-emulator-v1.19.8.jar")
PORT, PROJECT = 18186, "demo-tm-bugfix"
BASE = f"projects/{PROJECT}/databases/(default)/documents"
failures = 0


def b64(obj):
    return base64.urlsafe_b64encode(json.dumps(obj).encode()).rstrip(b"=").decode()


def token(uid):
    now = int(time.time())
    claims = {"sub": uid, "user_id": uid, "aud": PROJECT, "iss": f"https://securetoken.google.com/{PROJECT}",
              "iat": now, "exp": now + 3600, "auth_time": now, "firebase": {"sign_in_provider": "custom", "identities": {}}}
    return f"{b64({'alg': 'none', 'typ': 'JWT'})}.{b64(claims)}."


def call(method, path, body=None, auth="owner"):
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=20)
    c.request(method, path, json.dumps(body) if body is not None else None,
              {"Content-Type": "application/json", "Authorization": f"Bearer {auth}"})
    r = c.getresponse()
    data = r.read()
    c.close()
    return r.status, data


def v(x):
    if isinstance(x, bool): return {"booleanValue": x}
    if isinstance(x, int): return {"integerValue": str(x)}
    if isinstance(x, list): return {"arrayValue": {"values": [v(i) for i in x]}}
    if isinstance(x, dict): return {"mapValue": {"fields": {k: v(i) for k, i in x.items()}}}
    return {"stringValue": x}


def put(path, fields, mask=None, exists=None):
    w = {"update": {"name": f"{BASE}/{path}", "fields": {k: v(x) for k, x in fields.items()}}}
    if mask is not None: w["updateMask"] = {"fieldPaths": mask}
    if exists is not None: w["currentDocument"] = {"exists": exists}
    return w


def bump(uid):
    return {"transform": {"document": f"{BASE}/users/{uid}/scheduleWriteState/current",
                          "fieldTransforms": [{"fieldPath": "revision", "increment": {"integerValue": "1"}}]}}


def commit(name, writes, auth, expected):
    global failures
    status, data = call("POST", f"/v1/{BASE}:commit", {"writes": writes}, auth)
    ok = status == expected
    failures += not ok
    print("ok  " if ok else "NG  ", name, status, "" if ok else data[:300])


def main():
    for part in (JAVA, JAR):
        if not part.exists(): sys.exit(f"ありません: {part}")
    WORK.mkdir(parents=True, exist_ok=True)
    log = (WORK / "emulator.log").open("w")
    p = subprocess.Popen([str(JAVA), "-Xmx512m", f"-Djava.io.tmpdir={WORK}", "-jar", str(JAR), "--host", "127.0.0.1", "--port", str(PORT),
                          "--project_id", PROJECT, "--rules", str(ROOT / "firestore.rules"), "--single_project_mode", "true"],
                         stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
    try:
        for _ in range(60):
            try:
                if call("GET", "/")[0] == 200: break
            except OSError:
                pass
            if p.poll() is not None: sys.exit("エミュレータが起動しません")
            time.sleep(1)
        uid, other = "u-" + uuid.uuid4().hex[:8], "u-other"
        me = token(uid)
        user = f"users/{uid}"
        cat = lambda i: put(f"{user}/categories/{i}", {"id": i}, mask=["id"], exists=True)
        commit("新しい利用者と初期カテゴリを一緒に作る",
               [put(user, {"id": uid}), put(f"{user}/categories/study", {"id": "study", "name": "読書", "colorHex": "#FF6B6B", "isDefault": True}),
                put(f"{user}/categories/work", {"id": "work", "name": "仕事", "colorHex": "#4DABF7", "isDefault": True})], me, 200)
        commit("絵を付けたカテゴリを足す",
               [put(f"{user}/categories/eng", {"id": "eng", "name": "英語", "colorHex": "#D6336C", "isDefault": False, "icon": "music"})], me, 200)
        commit("今あるカテゴリに絵を足す",
               [put(f"{user}/categories/study", {"id": "study", "name": "読書", "colorHex": "#E8590C", "isDefault": True, "icon": "book"},
                    mask=["id", "name", "colorHex", "isDefault", "icon"], exists=True)], me, 200)
        commit("ほかの利用者のカテゴリには書けない",
               [put(f"{user}/categories/eng", {"icon": "heart"}, mask=["icon"], exists=True)], token(other), 403)
        base = {"id": "s1", "title": "朝活", "startTime": "07:00", "endTime": "07:30", "repeatType": "weekly", "repeatDays": ["mon", "tue"],
                "categoryId": "study", "isProtectedTime": True, "preNotifyMinutesList": [], "followUpMinutesList": [15]}
        commit("予定を作る", [put(f"{user}/schedules/s1", base), cat("study"), bump(uid)], me, 200)
        past = {"until": "2026-12-26", "startTime": "07:00", "endTime": "07:30", "repeatType": "weekly", "repeatDays": ["mon", "tue"],
                "categoryId": "study", "isProtectedTime": True}
        new = dict(base, startTime="06:00", endTime="06:30", pastVersions=[past], recurrenceStartDay="2026-12-26", categoryId="work")
        commit("「今後すべて」の変更（pastVersions・recurrenceStartDay）",
               [put(f"{user}/schedules/s1", new, mask=list(new), exists=True), cat("work"), bump(uid)], me, 200)
        # 催促（support）は省略できる項目。切った状態は、中身のない support で表す（詳細設計15-1）
        nag = {"nag": {"everyMinutes": 5, "times": 6}}
        promise = dict(base, id="s2", title="寝る準備", support=nag)
        commit("催促を付けた約束を作る", [put(f"{user}/schedules/s2", promise), cat("study"), bump(uid)], me, 200)
        kept = dict(past, until="2026-12-31", support=nag, preNotifyMinutesList=[], followUpMinutesList=[15])
        weak = {"support": {}, "pastVersions": [kept], "recurrenceStartDay": "2026-12-31"}
        commit("催促を明日から切り、今日までの内容を残す", [put(f"{user}/schedules/s2", weak, mask=list(weak), exists=True), bump(uid)], me, 200)
        commit("別の利用者の催促の変更は断る", [put(f"{user}/schedules/s2", {"support": {}}, mask=["support"], exists=True)], token(other), 403)
        # 読む物（code）と、始め方（startMethod）も省略できる項目（FR-30）
        coded = {"support": dict(nag, code={"name": "歯磨き粉", "kind": "org.gs1.EAN-13", "value": "4900000000000"})}
        commit("約束に読む物を足す", [put(f"{user}/schedules/s2", coded, mask=list(coded), exists=True), bump(uid)], me, 200)
        # アプリ休み（lock）も省略できる項目。終わりの時刻を省くと、約束の終了まで（FR-31）
        for lock in ({}, {"until": "06:00"}):
            locked = {"support": dict(coded["support"], lock=lock)}
            commit(f"約束にアプリ休みを足す（{lock.get('until', '終了まで')}）", [put(f"{user}/schedules/s2", locked, mask=list(locked), exists=True), bump(uid)], me, 200)
        for method in ("code", "withoutCode"):
            begun = {"scheduleId": "s2", "date": "2026-12-31", "status": "inProgress", "startMethod": method}
            commit(f"始め方を残して開始する（{method}）", [cat("study"), put(f"{user}/records/s2_2026-12-31", begun, mask=list(begun)), bump(uid)], me, 200)
        back = {"scheduleId": "s2", "date": "2026-12-31", "status": "notStarted"}
        commit("取り消すと始め方も消す", [put(f"{user}/records/s2_2026-12-31", back, mask=[*back, "startMethod"]), bump(uid)], me, 200)
        commit("別の利用者は読む物を読み書きできない", [put(f"{user}/schedules/s2", {"support": nag}, mask=["support"], exists=True)], token(other), 403)
        excl = [{"from": "2026-12-07", "weekday": "mon", "holidayScope": "any"}]
        commit("上書きで曜日を外す", [put(f"{user}/schedules/s1", {"occurrenceExclusions": excl}, mask=["occurrenceExclusions"], exists=True), bump(uid)], me, 200)
        cut = [dict(excl[0], until="2026-12-26")]
        commit("更新番号を進めずに曜日を戻すと断る", [put(f"{user}/schedules/s1", {"occurrenceExclusions": cut}, mask=["occurrenceExclusions"], exists=True)], me, 403)
        commit("外れた曜日を戻す", [put(f"{user}/schedules/s1", {"occurrenceExclusions": cut}, mask=["occurrenceExclusions"], exists=True), bump(uid)], me, 200)
        ex = {"originalScheduleId": "s1", "date": "2026-12-29", "overrideFields": {"startTime": "10:00"}}
        commit("変更と同時に、開いた日の個別変更を直す",
               [put(f"{user}/schedules/s1", {"title": "読書"}, mask=["title"], exists=True), put(f"{user}/scheduleExceptions/s1_2026-12-29", ex), cat("work"), bump(uid)], me, 200)
        commit("statusのない理由の記録", [cat("work"), put(f"{user}/records/s1_2026-12-22", {"scheduleId": "s1", "date": "2026-12-22", "reason": "forgot"},
                                                   mask=["scheduleId", "date", "reason"]), bump(uid)], me, 200)
        commit("「今後すべて」の削除（endedFrom）", [put(f"{user}/schedules/s1", {"endedFrom": "2026-12-27"}, mask=["endedFrom"], exists=True), bump(uid)], me, 200)
        commit("終わった予定の過去の回を記録する", [cat("study"), put(f"{user}/records/s1_2026-12-21", {"scheduleId": "s1", "date": "2026-12-21", "status": "done"},
                                                        mask=["scheduleId", "date", "status"]), bump(uid)], me, 200)
        commit("消えたカテゴリを指す変更は断る", [put(f"{user}/schedules/s1", {"categoryId": "gone"}, mask=["categoryId"], exists=True), cat("gone"), bump(uid)], me, 404)
        commit("別の利用者の変更は断る", [put(f"{user}/schedules/s1", {"endedFrom": "2026-12-30"}, mask=["endedFrom"], exists=True)], token(other), 403)
        # いつもの日（savedSchedules）の直しと削除（2027-01-01）
        row = {"rowID": str(uuid.uuid4()), "title": "読書", "startTime": "07:00", "endTime": "07:30", "categoryId": "study",
               "isProtectedTime": True, "preNotifyMinutesList": [10], "followUpMinutesList": []}
        source = f"{user}/savedSchedules/{uuid.uuid4()}"
        gone = {"delete": f"{BASE}/{source}"}
        commit("いつもの日を作る", [put(source, {"name": "仕事の日", "rows": [row]}, exists=False), bump(uid)], me, 200)
        commit("名前と中身を直す", [put(source, {"name": "平日", "rows": [row, dict(row, rowID=str(uuid.uuid4()), startTime="09:00", endTime="12:00")]}, exists=True), bump(uid)], me, 200)
        commit("更新番号を進めない直しは断る", [put(source, {"name": "休日", "rows": [row]}, exists=True)], me, 403)
        commit("予定が1件もない形にはできない", [put(source, {"name": "平日", "rows": []}, exists=True), bump(uid)], me, 403)
        commit("名前を空にはできない", [put(source, {"name": " ", "rows": [row]}, exists=True), bump(uid)], me, 403)
        commit("時刻のない予定は断る", [put(source, {"name": "平日", "rows": [dict(row, startTime="")]}, exists=True), bump(uid)], me, 403)
        commit("別の利用者は直せない", [put(source, {"name": "平日", "rows": [row]}, exists=True)], token(other), 403)
        commit("別の利用者は削除できない", [gone], token(other), 403)
        commit("更新番号を進めない削除は断る", [gone], me, 403)
        commit("いつもの日を削除する", [gone, bump(uid)], me, 200)
        status, data = call("GET", f"/v1/{BASE}/{user}/schedules/s1", auth=me)
        fields = json.loads(data)["fields"]
        kept = fields["pastVersions"]["arrayValue"]["values"][0]["mapValue"]["fields"]["startTime"]["stringValue"] == "07:00" and fields["endedFrom"]["stringValue"] == "2026-12-27"
        print("ok  " if kept else "NG  ", "変更前の内容と終わりの日が残る")
        passed = failures == 0 and kept
        print("PASS" if passed else "FAIL")
        return 0 if passed else 1
    finally:
        os.killpg(p.pid, signal.SIGTERM)
        p.wait(timeout=20)


sys.exit(main())
