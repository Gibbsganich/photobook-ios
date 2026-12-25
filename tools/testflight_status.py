"""Fragt bei App Store Connect den Stand der TestFlight-Builds ab (nur lesend)."""
import os, time, json, urllib.request, urllib.parse
import jwt

BundleId = os.environ.get("BUNDLE_ID") or "com.gibbsganich.photobook"
KeyId = os.environ["ASC_KEY_ID"]
Issuer = os.environ["ASC_ISSUER_ID"]
Key = os.environ["ASC_KEY_P8"]

Token = jwt.encode({"iss": Issuer, "iat": int(time.time()), "exp": int(time.time()) + 900, "aud": "appstoreconnect-v1"},
                   Key, algorithm="ES256", headers={"kid": KeyId, "typ": "JWT"})


def Get(Path, **Params):
    Url = "https://api.appstoreconnect.apple.com/v1/" + Path
    if Params:
        Url += "?" + urllib.parse.urlencode(Params)
    Req = urllib.request.Request(Url, headers={"Authorization": "Bearer " + Token})
    try:
        with urllib.request.urlopen(Req) as R:
            return json.load(R)
    except urllib.error.HTTPError as E:
        print("FEHLER", E.code, Path, E.read().decode()[:500])
        return {"data": []}


Apps = Get("apps", **{"filter[bundleId]": BundleId})["data"]
print("Apps mit Bundle-ID", BundleId, ":", [(A["id"], A["attributes"]["name"]) for A in Apps])
for App in Apps:
    Builds = Get("builds", **{"filter[app]": App["id"], "sort": "-uploadedDate", "limit": 10,
                              "include": "preReleaseVersion,buildBetaDetail"})
    Included = {(I["type"], I["id"]): I for I in Builds.get("included", [])}
    print("Anzahl Builds:", len(Builds["data"]))
    for B in Builds["data"]:
        A = B["attributes"]
        Pre = B["relationships"]["preReleaseVersion"]["data"]
        Version = Included.get((Pre["type"], Pre["id"]), {}).get("attributes", {}).get("version") if Pre else None
        Detail = B["relationships"]["buildBetaDetail"]["data"]
        Beta = Included.get((Detail["type"], Detail["id"]), {}).get("attributes", {}) if Detail else {}
        print(f"Build {Version} ({A['version']}): hochgeladen {A['uploadedDate']}, Verarbeitung {A['processingState']}, "
              f"abgelaufen {A['expired']}, Verschlüsselung {A.get('usesNonExemptEncryption')}, "
              f"intern {Beta.get('internalBuildState')}, extern {Beta.get('externalBuildState')}")
    Groups = Get("betaGroups", **{"filter[app]": App["id"]})["data"]
    print("Testgruppen:", [(G["attributes"]["name"], "intern" if G["attributes"]["isInternalGroup"] else "extern",
                            "alle Builds automatisch" if G["attributes"].get("hasAccessToAllBuilds") else "Builds einzeln") for G in Groups])
    for G in Groups:
        Testers = Get(f"betaGroups/{G['id']}/betaTesters")["data"]
        GroupBuilds = Get(f"betaGroups/{G['id']}/builds")["data"]
        print(" ", G["attributes"]["name"], "– Tester:", [T["attributes"].get("email") for T in Testers],
              "– Builds:", [X["attributes"]["version"] for X in GroupBuilds])

# App-ID und iCloud-Einrichtung (nur lesend)
for Id in Get("bundleIds", **{"filter[identifier]": BundleId, "limit": 20})["data"]:
    if Id["attributes"]["identifier"] != BundleId:
        continue
    print("App-ID:", Id["attributes"]["identifier"], Id["attributes"]["name"])
    for C in Get(f"bundleIds/{Id['id']}/bundleIdCapabilities")["data"]:
        print("  Funktion:", C["attributes"]["capabilityType"], C["attributes"].get("settings"))
    for P in Get(f"bundleIds/{Id['id']}/profiles")["data"]:
        A = P["attributes"]
        print("  Profil:", A["name"], A["profileType"], A["profileState"], A["createdDate"])
