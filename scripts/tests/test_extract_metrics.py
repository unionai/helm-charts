import importlib.util
import textwrap
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "extract-metrics.py"
spec = importlib.util.spec_from_file_location("extract_metrics", SCRIPT)
extract_metrics = importlib.util.module_from_spec(spec)
spec.loader.exec_module(extract_metrics)


def test_rule_names_come_only_from_rule_entries(tmp_path):
    rules = tmp_path / "prometheusrule.yaml"
    rules.write_text(
        textwrap.dedent(
            """\
            groups:
              - name: example
                rules:
                  # Each node has its own timer and its own alert:
                  # - a comment that says record: or alert: names no rule.
                  - record: job:up:sum
                    expr: sum(up)
                  - alert: ExampleDown
                    expr: |
                      job:up:sum == 0
                    annotations:
                      description: >-
                        An alert: text that mentions the word names no rule.
            """
        )
    )
    result = extract_metrics.extract_from_prometheusrule(rules)
    assert result["alerts"] == {"ExampleDown"}
    assert result["recording_rules"] == {"job:up:sum"}
