"""Run against the local Auth/Firestore emulators with the repository's rules.

Use an empty demo-tm-sdk-stepb project. Only synthetic users created in this
run are used. Never read credentials, follow redirects, or use a remote host.
"""

import http.client
import json
import uuid


PROJECT = "demo-tm-sdk-stepb"
DOCUMENTS = f"/v1/projects/{PROJECT}/databases/(default)/documents"


def request(port, method, path, expected, payload=None, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=20)
    try:
        data = json.dumps(payload) if payload is not None else None
        conn.request(method, path, data, headers)
        response = conn.getresponse()
        if response.status != expected:
            raise AssertionError(f"{method} expected {expected}, got {response.status}")
        return json.loads(response.read())
    finally:
        conn.close()


def signup():
    return request(19096, "POST", "/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-key",
                   200, {"returnSecureToken": True})


def value(item):
    if isinstance(item, dict):
        return {"mapValue": {"fields": {key: value(v) for key, v in item.items()}}}
    if isinstance(item, list):
        return {"arrayValue": {"values": [value(v) for v in item]}}
    if isinstance(item, bool):
        return {"booleanValue": item}
    if isinstance(item, int):
        return {"integerValue": str(item)}
    return {"stringValue": item}


def main():
    request(19096, "GET", f"/emulator/v1/projects/{PROJECT}/config", 200)
    owner, other = signup(), signup()
    if owner["localId"] == other["localId"]:
        raise AssertionError("expected two independent test accounts")
    base = DOCUMENTS + "/users/" + owner["localId"] + "/"
    token = owner["idToken"]

    def read(path):
        return request(18086, "GET", base + path, 200, token=token)["fields"]

    guests = [other["idToken"], None]

    def owner_write(path, fields):
        payload = value(fields)["mapValue"]
        for guest in guests:
            request(18086, "PATCH", base + path, 403, payload, guest)
        request(18086, "PATCH", base + path, 200, payload, token)
        if read(path) != payload["fields"]:
            raise AssertionError("owner read-back differs from write")

    source, row_id, operation = (str(uuid.uuid4()) for _ in range(3))
    saved = "savedSchedules/" + source
    applied = f"appliedScheduleRows/applied_{source}_{row_id}_mon"
    state = "scheduleWriteState/current"
    receipt = "savedScheduleOperations/" + operation
    row = dict(rowID=row_id, title="demo", startTime="09:00", endTime="10:00",
               categoryId="demo", isProtectedTime=False,
               preNotifyMinutesList=[5], followUpMinutesList=[5])
    request(18086, "PATCH", base + saved, 403, value(dict(name="demo", rows=[]))["mapValue"], token)
    owner_write(saved, dict(name="demo", rows=[row]))
    version = dict(validFrom="2030-01-07", weekdayCondition="includeHolidays", content=row)
    owner_write(applied, dict(sourceID=source, rowID=row_id, weekday="mon", versions=[version]))
    print("PASS only owner creates saved schedule and applied row, empty rows rejected")

    result = dict(added=1, updated=0, removed=0, unchanged=0, skippedDuplicates=0,
                  weekdays=["mon"], weekdayCondition="includeHolidays",
                  scheduleIDs=[applied.split("/")[1]])
    record = dict(sourceID=source, requestDigest="a" * 64, effectiveDay="2030-01-07", result=result)

    def commit(revision, expected, actor):
        writes = [{"update": {"name": (base + path).removeprefix("/v1/"), **value(data)["mapValue"]}}
                  for path, data in [(state, {"revision": revision}), (receipt, record)]]
        request(18086, "POST", DOCUMENTS + ":commit", expected, {"writes": writes}, actor)

    for guest in guests:
        commit(1, 403, guest)
    commit(1, 200, token)
    commit(2, 403, token)
    if read(state) != value({"revision": 1})["mapValue"]["fields"]:
        raise AssertionError("rejected duplicate changed the revision")
    print("PASS only owner commits operation, duplicate rejected, revision stays at 1")

    for path in [saved, applied, state, receipt]:
        before = read(path)
        for guest in guests:
            request(18086, "GET", base + path, 403, token=guest)
        if read(path) != before:
            raise AssertionError("owner read-back changed")
        print("PASS", path.split("/")[0], "owner reads, other and signed out denied")

    owner_write(state, {"revision": 2})
    print("PASS only the owner advances the revision")


if __name__ == "__main__":
    main()
