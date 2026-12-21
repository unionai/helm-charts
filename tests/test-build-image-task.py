"""The bootstrap task publishes image artifacts without requesting CoPilot.

imagebuild writes its outputs itself; CoPilot's uploader would fail on the missing
/var/outputs/fully_qualified_image. Run with the flyte version the bootstrap image pins.
"""

import importlib.util
import os
import pathlib

from flyte._internal.runtime.task_serde import translate_task_to_wire
from flyte.models import SerializationContext

os.environ.setdefault("APP_VERSION", "test")
os.environ.setdefault("UNION_IMAGE_NAME_PREFIX", "example.com/union")

path = pathlib.Path(__file__).parents[1] / "charts/controlplane/files/build_image_task.py"
spec = importlib.util.spec_from_file_location("build_image_task", path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

sctx = SerializationContext(
    version="test", project="system", domain="production", org="o", code_bundle=None
)
template = translate_task_to_wire(module.build_image_task, sctx).task_template
pod = template.k8s_pod
assert not (pod.HasField("data_config") and pod.data_config.enabled), (
    f"build-image requests CoPilot: {pod.data_config}"
)
assert template.metadata.produces_artifacts, "build-image must enable output artifact extraction"
containers = pod.pod_spec.fields["containers"].list_value.values
main = next(
    c.struct_value for c in containers if c.struct_value.fields["name"].string_value == "main"
)
command = [v.string_value for v in main.fields["args"].list_value.values]
assert "--publish-image-artifact" in command, (
    f"build-image does not publish artifact metadata: {command}"
)
assert {v.key for v in template.interface.outputs.variables} == {"fully_qualified_image"}, (
    "artifact publication must preserve the build-image output contract"
)
print("build-image task: publishes image artifacts, preserves outputs, no CoPilot data loading")
