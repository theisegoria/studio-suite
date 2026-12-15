"""Exercise the workspace packer's target checks without opening Xcode or writing checkouts."""

import unittest
import xml.etree.ElementTree as ET

from workspace_source import APPLICATION, COMMAND, LIBRARY, TESTS, project_targets, validate_test_selection


def project(extra=True):
    objects = {}

    def add(label, kind, inputs):
        name = "Demo" + label
        objects[name] = {"isa": "PBXNativeTarget", "name": name, "productType": kind,
                         "productReference": "product" + label, "dependencies": []}
        objects["product" + label] = {"isa": "PBXFileReference", "path": name}
        for item in inputs:
            key = name + ":" + item
            objects[name]["dependencies"].append(key)
            objects[key] = {"isa": "PBXTargetDependency", "target": "Demo" + item}

    add("", APPLICATION, ["CLI", "Kit"])
    add("CLI", COMMAND, ["Kit"])
    add("Tests", TESTS, ["Kit"])
    add("Kit", LIBRARY, ["Capture"] if extra else [])
    if extra:
        add("Capture", LIBRARY, [])
    return objects


class WorkspaceTargets(unittest.TestCase):
    def test_extended_selection_is_complete_and_exclusive(self):
        root = ET.fromstring("<Scheme><TestAction><EnvironmentVariables/></TestAction></Scheme>")
        validate_test_selection(root, "Game Tools")
        variables = root.find("TestAction/EnvironmentVariables")
        for key in ("MOTION_HOLDOUT_FULL", "SKIN_FORCE_FULL", "SKIN_RELEASE_PREVIEW_FULL",
                    "STUDIO_HISTORY_LONG", "SVO_REFINED_LONG"):
            ET.SubElement(variables, "EnvironmentVariable", key=key, isEnabled="YES", value="1")
        validate_test_selection(root, "Game Tools Extended")
        with self.assertRaises(ValueError):
            validate_test_selection(root, "Game Tools")
        for item in variables:
            item.set("isEnabled", "NO")
            with self.assertRaises(ValueError):
                validate_test_selection(root, "Game Tools Extended")
            item.set("isEnabled", "YES")
        variables.append(variables[0])
        with self.assertRaises(ValueError):
            validate_test_selection(root, "Game Tools Extended")

    def test_basic_and_companion_layouts(self):
        for extra in [False, True]:
            self.assertEqual(len(project_targets("De mo", project(extra), set())), 4 + int(extra))

    def test_missing_embedded_cli(self):
        objects = project()
        objects["Demo"]["dependencies"].remove("Demo:CLI")
        with self.assertRaisesRegex(ValueError, "command-line"):
            project_targets("Demo", objects, set())

    def test_unreachable_library(self):
        objects = project()
        objects["DemoKit"]["dependencies"].clear()
        with self.assertRaisesRegex(ValueError, "Unreferenced"):
            project_targets("Demo", objects, set())

    def test_duplicate_product_in_another_project(self):
        with self.assertRaisesRegex(ValueError, "Conflicting workspace product"):
            project_targets("Demo", project(), {"democapture"})

    def test_bad_local_reference(self):
        objects = project()
        objects["DemoKit:Capture"]["target"] = "Unknown"
        with self.assertRaisesRegex(ValueError, "Unknown dependency"):
            project_targets("Demo", objects, set())

    def test_library_cycle(self):
        objects = project()
        objects["DemoCapture"]["dependencies"] = ["Demo:Kit"]
        with self.assertRaisesRegex(ValueError, "Cyclic"):
            project_targets("Demo", objects, set())

    def test_missing_kit_dependency(self):
        objects = project()
        objects["DemoTests"]["dependencies"].clear()
        with self.assertRaisesRegex(ValueError, "shared kit"):
            project_targets("Demo", objects, set())


if __name__ == "__main__":
    unittest.main()
