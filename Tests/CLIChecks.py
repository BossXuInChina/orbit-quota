import unittest,sys
from pathlib import Path
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Resources'))
import cli_versions as cli
class Checks(unittest.TestCase):
    def test_check_only(self):
        with patch.object(cli,'run',return_value='1.2.3') as call,patch.object(cli,'latest',return_value='1.2.4'):
            self.assertEqual(cli.main('agy')['state'],'available')
            call.assert_called_once_with(cli.tools['agy'],'--version')
            self.assertEqual(cli.main('agy','1.2.9')['state'],'changed')
            self.assertEqual(call.call_count,2)
    def test_install_and_readback(self):
        for name in cli.tools:
            with patch.object(cli,'run',side_effect=['1.1.1','','1.1.2']) as call,patch.object(cli,'latest',return_value='1.1.2'):
                self.assertEqual(cli.main(name,'1.1.2')['state'],'updated')
                self.assertTrue(call.call_args_list[1].kwargs['install'])
                self.assertEqual(call.call_args_list[-1].args[-1],'--version')
    def test_no_downgrade(self):
        self.assertFalse(cli.newer('2.0.2','2.0.21'))
        self.assertFalse(cli.newer('2.0.30','2.0.21-alpha.2'))
    def test_unchanged(self):
        with patch.object(cli,'run',side_effect=['1.1.1','','1.1.1']),patch.object(cli,'latest',return_value='1.1.2'):
            self.assertEqual(cli.main('agy','1.1.2')['state'],'failed')
unittest.main()
