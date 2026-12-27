"""Adds random typing slips to clean sentences, one per line or after a tab:
    python3 Tools/slips.py clean.txt > Tests/samples.tsv
Every run gives the same result. Nobody picked the sentences or the slips by
how well the app does on them."""
import random, sys

near = dict(zip("qwertyuiopasdfghjklzxcvbnm", ["wa", "qes", "wrd", "etf", "ryg", "tuh", "yij", "uok", "ipl", "ol", "qsz", "awdx", "sefc",
    "drgv", "fthb", "gyjn", "hukm", "jil", "kop", "asx", "zsdc", "xdfv", "cfgb", "vghn", "bhjm", "njk"]))
pick = random.Random(27)

def slip(word):
    """A swap, a missing, doubled or neighbouring letter."""
    at = pick.randrange(len(word))
    kind = pick.choices(["swap", "missing", "double", "near"], [45, 20, 15, 20])[0]
    if kind == "swap":
        at = min(at, len(word) - 2)
        return word[:at] + word[at + 1] + word[at] + word[at + 2:]
    if kind == "missing": return word[:at] + word[at + 1:]
    if kind == "double": return word[:at] + word[at] + word[at:]
    return word[:at] + pick.choice(near[word[at]]) + word[at + 1:]

for line in open(sys.argv[1]):
    want = line.rstrip("\n").split("\t")[-1]
    words = want.split(" ")
    able = [i for i, w in enumerate(words) if w.isalpha() and w.islower() and len(w) > 2]
    for i in pick.sample(able, min(len(able), pick.choice([1, 2, 2, 3]))):
        while words[i] == want.split(" ")[i]: words[i] = slip(words[i])
    # One sentence in four has a space typed a key early or late.
    if pick.random() < 0.25:
        i = pick.randrange(len(words) - 1)
        a, b = words[i], words[i + 1]
        if len(a) > 2 and len(b) > 2 and (a + b).isalpha():
            words[i:i + 2] = [a + b[0], b[1:]] if pick.random() < 0.5 else [a[:-1], a[-1] + b]
    print(" ".join(words) + "\t" + want)
