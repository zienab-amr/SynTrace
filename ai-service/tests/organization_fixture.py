"""Organization lifecycle backend for offline tests of other components."""
import unittest
from unittest.mock import patch


def active_organization():
    stub = patch("syntrace_ai.lifecycle.revision", return_value="initial")
    stub.start()
    unittest.addModuleCleanup(stub.stop)
