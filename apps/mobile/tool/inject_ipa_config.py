"""Put this computer's public.env into an unsigned IPA before sideloading.

Usage: python tool/inject_ipa_config.py IN.ipa OUT.ipa --api https://host

Only for unsigned builds: changing a signed app breaks its signature.
"""
import argparse
import zipfile
from pathlib import Path

ASSET = "/Frameworks/App.framework/flutter_assets/public.env"
ALLOWED = ("SUPABASE_URL", "SUPABASE_ANON_KEY", "GOOGLE_MAPS_API_KEY", "RAASTE_API_URL")


def config(source: Path, api: str) -> bytes:
    values = {}
    for line in source.read_text(encoding="utf-8-sig").splitlines():
        key, separator, value = line.partition("=")
        if separator and key.strip() in ALLOWED and value.strip():
            values[key.strip()] = value.strip()
    values["RAASTE_API_URL"] = api.rstrip("/")
    missing = [k for k in ("SUPABASE_URL", "SUPABASE_ANON_KEY") if k not in values]
    if missing:
        raise SystemExit(f"Missing in {source}: {', '.join(missing)}")
    return "".join(f"{k}={v}\n" for k, v in values.items()).encode()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--api", required=True, help="HTTPS address of your backend")
    parser.add_argument("--env", type=Path, default=Path(__file__).parents[1] / "public.env")
    args = parser.parse_args()
    # Release builds of the app ignore any backend address that is not HTTPS.
    if not args.api.startswith("https://"):
        raise SystemExit("--api must start with https://")
    if args.source.resolve() == args.output.resolve():
        raise SystemExit("Choose a different output file.")
    data = config(args.env, args.api)
    with zipfile.ZipFile(args.source) as old:
        matches = [i for i in old.infolist() if i.filename.endswith(ASSET)]
        if len(matches) != 1:
            raise SystemExit("This is not a Raaste IPA: public.env was not found.")
        with zipfile.ZipFile(args.output, "w") as new:
            for info in old.infolist():
                # Reusing the entry keeps file permissions and links intact.
                new.writestr(info, data if info is matches[0] else old.read(info))
    print(f"Wrote {args.output}")


if __name__ == "__main__":
    main()
