"""Run from project root using python -m Tests.profile_lsp."""

import json
import time
from pathlib import Path
from Sources.semantic import Mirror, Timings

lab = Path("research/lab").resolve()
mirror = Mirror(lab)
try:
    for phase, tree in (
        [("first", "analysis")]
        + [("warm", "analysis")] * 30
        + [("switch", "alt"), ("switch", "analysis")] * 3
    ):
        root = lab / tree
        name = "backend/api/src/main/kotlin/io/tolgee/api/v2/controllers/AllKeysController.kt"
        data = (root / name).read_text()
        position = dict(
            line=66, character=data.splitlines()[66].index("getDisabledLanguages") + 1
        )
        item = dict(root=str(root), path=name, text=data, position=position)
        for attempt in range(45):
            timer = Timings()
            answer = mirror.handle(item, timer)
            hits = answer["hits"]
            print(
                json.dumps(
                    dict(
                        phase=phase,
                        tree=tree,
                        attempt=attempt,
                        line=hits[0]["line"] if hits else None,
                        ms={k: round(v, 4) for k, v in timer.ms.items()},
                    )
                ),
                flush=True,
            )
            if hits:
                break
            time.sleep(1)
        assert len(hits) == 1 and hits[0]["line"] == (
            669 if tree == "analysis" else 657
        )
        assert hits[0]["path"].endswith("/KeyService.kt")
finally:
    mirror.close()
