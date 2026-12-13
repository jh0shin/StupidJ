"""Opt-in real Tolgee/Gradle integration test. No writes to either checkout."""

from pathlib import Path
from Sources.semantic import Mirror
import time

start = time.monotonic()
lab = Path("research/lab").resolve()
mirror = Mirror(lab)
try:
    for root, line in [(lab / "analysis", 669)] + [
        (lab / "alt", 657),
        (lab / "analysis", 669),
    ] * 3:
        src = (
            root
            / "backend/api/src/main/kotlin/io/tolgee/api/v2/controllers/AllKeysController.kt"
        )
        data = src.read_text()
        request = dict(
            root=str(root),
            path=str(src.relative_to(root)),
            text=data,
            position=dict(
                line=66,
                character=data.splitlines()[66].index("getDisabledLanguages") + 1,
            ),
        )

        for _ in range(45):
            answer = mirror.handle(request)
            print(
                round(time.monotonic() - start, 2),
                mirror.server.proc.pid,
                answer,
                flush=True,
            )
            if answer["hits"]:
                break
            time.sleep(1)
        assert len(answer["hits"]) == 1 and answer["hits"][0]["line"] == line
        assert answer["hits"][0]["path"].endswith("/KeyService.kt")
finally:
    mirror.close()
