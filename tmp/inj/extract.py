#!/usr/bin/env python3
"""Extracts the app's real injection scripts out of StyleSheetProvider.swift.

Processes Swift multiline-string escapes the way the compiler does, applies the
same placeholder substitution patchScript() does, and writes plain JS files the
harness can run. Fails loudly if anything is left unsubstituted.
"""
import os
import sys

ROOT = "/home/user/rork-app"
SWIFT = os.path.join(ROOT, "ios/FaceSwapLiveApp/Services/StyleSheetProvider.swift")
GEN = os.path.join(ROOT, "tmp/inj/gen")

KEY = os.environ.get("KEY", "0123456789abcdef")
TOKEN = os.environ.get("TOKEN", "t0123456789abcdef012345")
NP = os.environ.get("NP", "false")
HARD = os.environ.get("HARD", "false")
MASK = os.environ.get("MASK", "true")
CAPMODE = os.environ.get("CAPMODE", "auto")


def unescape(s: str) -> str:
    out = []
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if c == "\\" and i + 1 < n:
            nx = s[i + 1]
            if nx == "\\":
                out.append("\\")
                i += 2
                continue
            if nx == '"':
                out.append('"')
                i += 2
                continue
            if nx == "(":
                depth = 1
                j = i + 2
                while j < n and depth:
                    if s[j] == "(":
                        depth += 1
                    elif s[j] == ")":
                        depth -= 1
                    j += 1
                out.append("\x00" + s[i + 2 : j - 1] + "\x00")
                i = j
                continue
            out.append(c)
            i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def extract_block(src: str, start_marker: str, include_marker_quotes: bool) -> str:
    i = src.index(start_marker)
    if include_marker_quotes:
        o = i + len(start_marker) - 3  # marker ends with the opening """
    else:
        o = src.index('"""', i)
    k = o + 3
    if k < len(src) and src[k] == "\n":
        k += 1
    e = src.index('"""', k)
    return unescape(src[k:e])


def main() -> int:
    src = open(SWIFT, encoding="utf-8").read()
    os.makedirs(GEN, exist_ok=True)

    def sub_placeholders(text: str) -> str:
        return (
            text.replace("__FSL_NP__", NP)
            .replace("__FSL_HARD__", HARD)
            .replace("__FSL_MASK__", MASK)
            .replace("__FSL_CAPMODE__", CAPMODE)
            .replace("__FSL_KEY__", KEY)
            .replace("__FSL_TOKEN__", TOKEN)
        )

    body = extract_block(src, 'private static let patchScriptBody: String = """', True)
    patch_default = sub_placeholders(body)
    patch_hard = (
        body.replace("__FSL_NP__", NP)
        .replace("__FSL_HARD__", "true")
        .replace("__FSL_MASK__", "true")
        .replace("__FSL_CAPMODE__", CAPMODE)
        .replace("__FSL_KEY__", KEY)
        .replace("__FSL_TOKEN__", TOKEN)
    )

    constraint = extract_block(src, "static var constraintLoggingScript: String {", False)
    accessor = "window[Symbol.for('fsl%s')]('%s')" % (KEY, TOKEN)
    constraint = constraint.replace(
        "\x00StyleSheetProvider.fslStateAccessorJS\x00", accessor
    )

    for name, text in (
        ("gen/patch.js", patch_default),
        ("gen/patch_hard.js", patch_hard),
        ("gen/constraint.js", constraint),
    ):
        if "\x00" in text:
            print("FAIL: unresolved Swift interpolation in %s" % name)
            return 1
        if "__FSL_" in text:
            print("FAIL: unresolved placeholder in %s" % name)
            return 1
        with open(os.path.join(GEN, os.path.basename(name)), "w", encoding="utf-8") as f:
            f.write(text)
        print("wrote tmp/inj/%s (%d bytes)" % (name, len(text)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
