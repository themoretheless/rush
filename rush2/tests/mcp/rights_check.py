"""Compares compiler/rights.r with a list of decisions and with a reference for addresses. rights_check.py PROGRAM"""
import ipaddress, random, subprocess, sys, tempfile

H, R = "/Users/ann", "/Users/ann/shop"
NORM = [  # right, normal form or None
    ("fs.read:data/", f"fs.read:{R}/data/"), ("fs.read:./", f"fs.read:{R}/"), ("fs.read:.", f"fs.read:{R}/"), ("fs.read:a//b/./c.txt", f"fs.read:{R}/a/b/c.txt"),
    ("fs.read:~/notes.txt", f"fs.read:{H}/notes.txt"), ("fs.read:~/", None), ("fs.read:~", None), ("fs.read:/", None), ("fs.read:/Users/", None), ("fs.read:/Users/ann/", None),
    ("fs.read:/Users/ann/shop/../../bob/x", None), ("fs.read:../x", None), ("fs.read:..", None), ("fs.read:a/..", None), ("fs.read:...", f"fs.read:{R}/..."),
    ("fs.read:~bob/x", None), ("fs.read:", None), ("fs.read", None), ("fs.read:/Users/ann/Library/x", None), ("fs.read:~/library/Keychains/a", None),
    ("fs.read:~/.config/rush/rights.toml", None), ("fs.read:~/.CONFIG/Rush/rights.toml", None), ("fs.read:/dev/disk0", None), ("fs.read:.env", f"fs.read:{R}/.env"),
    ("fs.write:out/", f"fs.write:{R}/out/"), ("fs.write:./", None), ("fs.write:.", None), ("fs.write:/Users/ann/shop", f"fs.write:{R}"), ("fs.write:/Users/ann/shop/", None), ("fs.write:/tmp/x/", None),
    ("fs.write:/tmp/x.txt", "fs.write:/tmp/x.txt"), ("fs.write:src/a.rush", None), ("fs.write:src/a.RUSH", None), ("fs.write:src/a.r", None), ("fs.write:src/a.R", None), ("fs.write:rush.toml", None), ("fs.write:Rush.Lock", None),
    ("fs.write:.git/hooks/pre-commit", None), ("fs.write:.GIT/config", None), ("fs.write:sub/.Git/x", None), ("fs.write:.claude/settings.json", None), ("fs.write:.mcp.json", None),
    ("fs.write:~/.zshrc", None), ("fs.write:.github/", None), ("fs.write:~/.ssh/id", None), ("fs.write:out/.x", None), ("fs.write:out/.x/y.txt", None), ("fs.write:out/\u200c.git/x", None),
    ("fs.write:src/a.ru\u017fh", None), ("fs.write:RU\u017fH.toml", None), ("fs.write:rush.loc\u212a", None), ("fs.write:ru\u200csh.toml", None), ("fs.write:a.r\u206aush", None), ("fs.write:r\ufeffush.lock", None),
    ("fs.write:a.rushx", f"fs.write:{R}/a.rushx"), ("fs.write:a.rs", f"fs.write:{R}/a.rs"), ("fs.write:a.ru\u017f", f"fs.write:{R}/a.ru\u017f"), ("fs.write:x\u017f.txt", f"fs.write:{R}/x\u017f.txt"),
    ("fs.read:~/.conf\u0131g/rush/x", f"fs.read:{H}/.conf\u0131g/rush/x"), ("fs.read:~/.con\ufb01g/rush/x", None), ("fs.read:~/.config/ru\u017fh/x", None), ("fs.read:~/L\u200dibrary/x", None),
    ("net:api.github.com", "net:api.github.com:443"), ("net:http://a.b", None), ("net:a.b/x", None), ("fs.write:out/*", None), ("fs.read:/a/*.txt", None), ("net:API.GitHub.com:80", "net:api.github.com:80"), ("net:*.example.com", None), ("net:*", None), ("net:*.", None),
    ("net:a.*.b", None), ("net:localhost:8080", "net:localhost:8080"), ("net:127.0.0.1:1", "net:127.0.0.1:1"), ("net:0x7f.1", None), ("net:2130706433", None), ("net:127.1", None), ("net:0177.0.0.1", None),
    ("net:[::1]:80", "net:[0000:0000:0000:0000:0000:0000:0000:0001]:80"), ("net:::1", "net:[0000:0000:0000:0000:0000:0000:0000:0001]:443"),
    ("net:[::ffff:127.0.0.1]:80", "net:[0000:0000:0000:0000:0000:ffff:7f00:0001]:80"), ("net:https://a.b", None), ("net:a.b/c", None), ("net:a b", None), ("net:a.b:0", None), ("net:a.b:65536", None),
    ("net:a.b:", None), ("net:-a.b", None), ("net:a-.b", None), ("net:a..b", None), ("net:.a", None), ("net:a.", None), ("net:", None), ("net", None), ("net:xn--bcher-kva.example", "net:xn--bcher-kva.example:443"),
    ("net:git.corp.example:443:local", "net:git.corp.example:443:local"), ("net:git.corp.example:local", "net:git.corp.example:443:local"), ("net:[fd12::1]:22:local", "net:[fd12:0000:0000:0000:0000:0000:0000:0001]:22:local"),
    ("net::local", None), ("net:local", "net:local:443"), ("net:a.b:443:local:local", None), ("net:a.b:443:LOCAL", None), ("listen:8080:local", None),
    ("fs.read:/System/Volumes/Data/x/y", "fs.read:/x/y"), ("fs.read:/System/Volumes/Data/Users/ann/shop/a/", f"fs.read:{R}/a/"), ("fs.read:/SYSTEM/volumes/Data/Users/ann/Library/x", None), ("fs.read:/System/Volumes/Data", None),
    ("fs.read:/System/Volumes/Data/", None), ("fs.read:/System/Volumes/Data/Users/ann", None), ("fs.write:/System/Volumes/Data/Users/ann/shop/a.rush", None), ("fs.read:/System/Volumes/Database/x", "fs.read:/System/Volumes/Database/x"),
    ("fs.read://System//Volumes/./Data/System/Volumes/Data/x", "fs.read:/x"), ("fs.read:/.vol/16777234/2", None), ("fs.read:/.nofollow/Users/ann/x", None), ("fs.read:/.resolve/1/x", None),
    ("net:0.0.0.0:80", None), ("net:0.1.2.3", None), ("net:[::]:80", None), ("net:[::ffff:0.0.0.0]:80", None), ("net:0.0.0.0:80:local", None), ("net:0.pool.example.org", "net:0.pool.example.org:443"),
    ("net:[::2]:80", "net:[0000:0000:0000:0000:0000:0000:0000:0002]:80"), ("listen:[::]:80", "listen:[0000:0000:0000:0000:0000:0000:0000:0000]:80"),
    ("net:b\u00fccher.example", None), ("listen:8080", "listen:127.0.0.1:8080"), ("listen:0.0.0.0:8080", "listen:0.0.0.0:8080"), ("listen:0", "listen:127.0.0.1:0"), ("listen:0.0.0.0:0", "listen:0.0.0.0:0"), ("listen:[::1]", None), ("net:a.b:0", None), ("listen:99999", None), ("listen:x", None),
    ("proc:git", "proc:git"), ("proc:/usr/bin/git", "proc:/usr/bin/git"), ("proc:a/b", None), ("proc:git status", None), ("proc:$(x)", None), ("env:HOME", "env:HOME"), ("env:A B", None), ("env:A=B", None),
    ("mcp:github.list_issues", "mcp:github.list_issues"), ("mcp.github.list_issues", "mcp:github.list_issues"), ("mcp:github", None), ("mcp:github.", None), ("mcp:a.b.c", None), ("mcp", None),
    ("edit", "edit"), ("edit:x", None), ("deps", "deps"), ("fs", None), ("fs.readx:a", None), ("FS.READ:a", None), ("sudo", None), ("", None)]
BROAD = [  # the same for a person
    ("fs.read", "fs.read"), ("net", "net"), ("fs.write:", "fs.write"), ("net:*.example.com", "net:*.example.com:443"), ("net:*.corp.example:443:local", "net:*.corp.example:443:local"), ("net:*", None),
    ("fs.write:.github/", f"fs.write:{R}/.github/"), ("fs.write:.git/config", f"fs.write:{R}/.git/config"), ("fs.write:~/.zshrc", f"fs.write:{H}/.zshrc"), ("fs.write:~/.config/rush/rights.toml", None),
    ("fs.write:src/a.rush", None), ("fs.write:./", None), ("fs.read:~/", None), ("fs.read:/", None), ("edit", "edit"), ("mcp:github", None)]
SHOW = {"fs.read:data/": "fs.read:data/", "fs.read:./": "fs.read:./", "fs.read:~/notes.txt": "fs.read:~/notes.txt", "net:api.github.com": "net:api.github.com", "net:API.GitHub.com:80": "net:api.github.com:80",
        "listen:8080": "listen:8080", "fs.write:/tmp/x.txt": "fs.write:/tmp/x.txt"}
COVER = [("fs.read:/a/", "fs.read:/a/b", 1), ("fs.read:/a/", "fs.read:/a", 1), ("fs.read:/a/", "fs.read:/ab", 0), ("fs.read:/a/", "fs.read:/a/.env", 0), ("fs.read:/a/", "fs.read:/a/b/.git/config", 0),
    ("fs.read:/a/.github/", "fs.read:/a/.github/w/x.yml", 1), ("fs.read:/a/.github/", "fs.read:/a/.github/.x", 0), ("fs.read:/a/.env", "fs.read:/a/.env", 1), ("fs.read:/a/.env", "fs.read:/a/.env2", 0),
    ("fs.read:/a/b", "fs.read:/a/b/c", 0), ("fs.read:/a/", "fs.write:/a/b", 0), ("fs.write:/a/", "fs.read:/a/b", 0), ("fs.read", "fs.read:/x/.y", 1), ("net", "net:a.b:80", 1), ("net:a.b:443", "net:a.b:443", 1),
    ("net:a.b:443", "net:a.b:80", 0), ("net:*.a.b:443", "net:x.a.b:443", 1), ("net:*.a.b:443", "net:x.y.a.b:443", 1), ("net:*.a.b:443", "net:a.b:443", 0), ("net:*.a.b:443", "net:xa.b:443", 0),
    ("net:*.a.b:443", "net:x.a.b:80", 0), ("net:*.a.b:443", "net:.a.b:443", 0),
    ("net", "net:a.b:443:local", 0), ("net", "net:localhost:80", 0), ("net", "net:127.0.0.1:80", 0), ("net", "net:10.0.0.1:443", 0), ("net", "net:169.254.169.254:80", 0), ("net", "net:[::1]:80", 0), ("net", "net:[::ffff:10.0.0.1]:80", 0), ("net", "net:1.1.1.1:443", 1), ("net", "net:[2606:2800::1]:443", 1), ("net", "net:localhost.example.com:80", 1), ("net:10.0.0.1:443", "net:10.0.0.1:443", 1), ("net:localhost:80", "net:localhost:80", 1), ("net:a.b:443", "net:a.b:443:local", 0), ("net:a.b:443:local", "net:a.b:443:local", 1), ("net:a.b:443:local", "net:a.b:443", 0), ("net:*.a.b:443:local", "net:x.a.b:443:local", 1),
    ("net:*.a.b:443", "net:x.a.b:443:local", 0), ("fs.write:/a/", "fs.write:/a/\u200c.git/x", 0), ("fs.write:/a/", "fs.write:/a/b\u200c.git/x", 1), ("fs.write", "fs.write:/a/.git", 1), ("fs.read:/a/", "fs.read:/A/b", 0), ("env:A", "env:A", 1), ("env:A", "env:AB", 0), ("env", "env:X", 1), ("mcp:g.a", "mcp:g.b", 0), ("mcp:g.a", "mcp:g.a", 1),
    ("proc:/usr/bin/git", "proc:/usr/bin/git", 1), ("proc:/usr/bin/git", "proc:/tmp/git", 0), ("edit", "edit", 1), ("edit", "deps", 0), ("listen:127.0.0.1:80", "listen:0.0.0.0:80", 0), ("listen:127.0.0.1:0", "listen:127.0.0.1:0", 1), ("listen:127.0.0.1:0", "listen:127.0.0.1:80", 0), ("listen:127.0.0.1:80", "listen:127.0.0.1:0", 0)]

EXTRA = [ipaddress.ip_network(x) for x in ("192.88.99.0/24", "2002::/16", "3fff::/20", "2001::/23", "64:ff9b:1::/48", "2001:db8::/32", "192.0.0.0/24")]
def public(a):
    a = ipaddress.ip_address(a)
    if a.version == 6 and a.ipv4_mapped: return public(a.ipv4_mapped)
    if a.version == 6 and a in ipaddress.ip_network("64:ff9b::/96"): return public(ipaddress.ip_address(int(a) & 0xffffffff))
    if any(a.version == n.version and a in n for n in EXTRA): return False
    if a.version == 6 and a not in ipaddress.ip_network("2000::/3"): return False
    return a.is_global and not a.is_multicast and not a.is_reserved

def main():
    rnd = random.Random(7)
    lines, want = [], []
    for r, n in NORM:
        lines.append(f"n\t{r}\t")
        want.append(("n", n, SHOW.get(r)))
    for r, n in BROAD:
        lines.append(f"N\t{r}\t")
        want.append(("n", n, None))
    for a, b, y in COVER:
        lines.append(f"c\t{a}\t{b}"); want.append(("=", "yes" if y else "no", None))
    ips = ["0.0.0.0", "10.1.2.3", "100.64.0.1", "100.63.255.255", "100.128.0.0", "127.0.0.1", "169.254.169.254", "172.15.0.1", "172.16.0.1", "172.31.255.255", "172.32.0.1", "192.168.0.1", "192.0.0.1", "192.0.2.1", "192.0.1.1",
           "198.18.0.1", "198.20.0.1", "198.51.100.7", "203.0.113.9", "224.0.0.1", "239.1.1.1", "240.0.0.1", "255.255.255.255", "8.8.8.8", "93.184.215.14", "::1", "::", "fe80::1", "fc00::1", "fd12::1", "ff02::1",
           "::ffff:127.0.0.1", "::ffff:8.8.8.8", "64:ff9b::7f00:1", "64:ff9b::808:808", "64:ff9b:1::1", "2001:db8::1", "2001:4860:4860::8888", "2002:7f00:1::", "2606:2800:220:1::1", "3fff::1", "2001::1", "1::", "2001:200::1", "100::1"]
    for _ in range(3000):
        ips.append(str(ipaddress.ip_address(rnd.getrandbits(32))))
        ips.append(str(ipaddress.ip_address(rnd.choice([rnd.getrandbits(128), (0x2 << 124) | rnd.getrandbits(125), (0xffff << 32) | rnd.getrandbits(32), (0x2001 << 112) | rnd.getrandbits(112), rnd.getrandbits(40)]))))
    for a in ips:
        lines.append(f"i\t{a}\t"); want.append(("=", "public" if public(a) else "private", None))
    for a in ("1.2.3", "1.2.3.4.5", "256.1.1.1", "01.2.3.4", "1.2.3.4 ", "0x1.2.3.4", ":::", "1:2:3:4:5:6:7", "1:2:3:4:5:6:7:8:9", "1::2::3", "12345::", "::1%lo0", "g::", "", ":", "1:2:3:4:5:6:7:"):
        lines.append(f"i\t{a}\t"); want.append(("=", "bad", None))
    with tempfile.NamedTemporaryFile("wb", suffix=".txt") as f:
        f.write(("\n".join(lines) + "\n").encode()); f.flush()
        got = subprocess.run([sys.argv[1], f.name], capture_output=True, stdin=subprocess.DEVNULL, timeout=60).stdout.decode().split("\n")[:-1]
    bad = 0
    if len(got) != len(want): print(f"rights: {len(got)} answers for {len(want)} lines"); return 1
    for l, w, g in zip(lines, want, got):
        ok = g == w[1] if w[0] == "=" else (g.startswith("no ") if w[1] is None else g.startswith("ok " + w[1] + " | ") and (w[2] is None or g.endswith(" | " + w[2])))
        if not ok:
            bad += 1
            if bad < 15: print("DIFFERENT", repr(l), "want", w, "got", g)
    print(f"rights: {len(want)} decisions, {bad} differences")
    return 1 if bad else 0

sys.exit(main())
