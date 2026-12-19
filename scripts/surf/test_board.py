import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import board as b
import protect as p
from test_evaluate import payload, CATALOG, NOW


class ScorecardTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root/"windows").mkdir()
        self.write("status.json",dict(ponce=dict(issued=NOW),windows=dict(issued=NOW),graded_through=NOW))
        self.write("backup.json",dict(ok=True,completed=NOW,verified=NOW))
        self.write("watch.json",dict(checked=NOW))
        self.write("review.json",dict(checked=NOW,records={}))
        (self.root/"prospective.csv").write_text(
            "issued_utc,horizon_h,method,observed_utc,last_ft,predicted_ft,actual_ft\n"
            "2026-12-17T12:35:00Z,3,both,2026-12-17T15:58:00Z,2.5,2.8,3\n")

    def write(self,name,doc):
        (self.root/name).write_text(json.dumps(doc))

    def view(self, now=NOW):
        return b.dashboard(self.root,self.root,self.root,now)

    def snapshot(self,*reports):
        return b.voice_snapshot(dict(limited=False,reports=reports),CATALOG,self.root,NOW)

    def test_voice_edits_and_deletion(self):
        (self.root/"voice.enabled").touch()
        doc = payload()
        doc["report"]["source"] = "siri"
        doc["report"]["confirmed"] = False
        self.write("voice.json",self.snapshot(doc))
        self.assertEqual(self.view()["reports"][0]["grades"],{})
        doc["report"].update(confirmed=True,revision=2,labels={"size":"Knee"})
        self.write("voice.json",self.snapshot(doc))
        self.assertEqual(self.view()["reports"][0]["grades"],{"size":"miss"})
        self.write("voice.json",self.snapshot())
        self.assertEqual(self.view()["reports"],[])

    def test_no_prose_or_keys(self):
        (self.root/"voice.enabled").touch()
        doc = payload()
        doc["report"]["source"] = "note"
        snapshot = self.snapshot(doc)
        self.write("voice.json",snapshot)
        self.write("review.json",dict(checked=NOW,records={"private-id":dict(
            comparison=snapshot["entries"][0]["comparison"],state="ready",signature=[123],visual={"hidden":"media"})}))
        view = self.view()
        self.assertEqual([r["source"] for r in view["reports"]],["video","note"])
        for word in ("secret","private note","private-id","test phrase","signature","hidden"):
            self.assertNotIn(word,json.dumps(view))
            self.assertNotIn(word,json.dumps(snapshot))
        self.assertNotIn(b"</script><script>",b.page({"unsafe":"</script><script>"}))
        self.assertRaises(ValueError,self.snapshot,payload())

    def test_stale_and_failed_schedules(self):
        first = self.view()
        self.assertEqual(first["points"][0]["pred"],2.8)
        self.assertEqual(sum(h["state"]=="pending" for h in first["health"]),1)
        (self.root/"voice.enabled").touch()
        doc=payload()
        doc["report"]["source"]="note"
        self.write("voice.json",self.snapshot(doc))
        self.write("backup.json",dict(ok=False,completed=NOW))
        self.write("status.json",dict(ponce=dict(issued=NOW,method="missing"),windows=dict(issued=NOW)))
        stale=self.view(NOW+1800)
        self.assertFalse(stale["reports"])
        state={h["name"]:h["state"] for h in stale["health"]}
        self.assertEqual(state["Voice & notes"],"late")
        self.assertEqual(state["Encrypted backup"],"error")
        self.assertEqual(state["Ponce buoy"],"error")
        self.assertEqual(state["Surf windows"],"ok")
        self.assertEqual(state["Video review"],"late")

    def test_warning_once_then_recovery(self):
        with patch.object(b,"voices"),patch.object(p,"backup"),patch.object(b.subprocess,"run") as note, \
             patch.object(b,"dashboard",return_value=dict(health=[dict(name="Ponce buoy",state="late")])) as dash:
            note.return_value.returncode=0
            b.monitor(self.root)
            b.monitor(self.root)
            note.assert_called_once()
            dash.return_value={"health":[]}
            b.monitor(self.root)
            self.assertEqual(note.call_count,2)

    def test_missing_or_swapped_external_drive(self):
        with patch.object(p,"STAMP",self.root/"backup.json"),patch.object(p,"restic") as cmd, \
             patch.object(Path,"is_mount",return_value=False):
            self.assertRaises(ValueError,p.backup,True)
            cmd.assert_not_called()
            self.assertFalse(json.loads(p.STAMP.read_bytes())["ok"])
        with patch.object(Path,"is_mount",return_value=True),patch.object(p.subprocess,"check_output",
             return_value=plistlib.dumps({"VolumeUUID":"other","MountPoint":str(p.VOLUME)})):
            self.assertRaises(ValueError,p.target)

    def test_backup_never_selects_enrollment_or_recovery_keys(self):
        for path in p.sources():
            self.assertFalse(p.KEY.is_relative_to(path))
            self.assertFalse((b.evaluate.FIELD/"report.key").is_relative_to(path))
            self.assertFalse((b.evaluate.FIELD/"archive.key").is_relative_to(path))

    def test_monitor_does_not_wait_on_drive(self):
        with patch.object(b,"voices") as sync, patch.object(p,"backup") as backup:
            with patch.object(b,"dashboard",return_value=dict(health=[])):
                b.monitor(self.root)
        sync.assert_called_once()
        backup.assert_not_called()

    def test_scheduled_backup_after_timeout_preserves_last_success(self):
        from subprocess import TimeoutExpired
        stamp = self.root/"backup.json"
        (self.root/"repo.id").write_text("expected")
        with patch.object(p.time,"time",return_value=NOW+8*86400),patch.object(p,"STAMP",stamp),patch.object(p,"ROOT",self.root),patch.object(p,"target"), \
             patch.object(p,"restic",side_effect=TimeoutExpired("probe",45)):
            with self.assertRaises(TimeoutExpired):
                p.backup()
            state = json.loads(stamp.read_bytes())
            self.assertEqual(state["completed"],NOW)
            self.assertTrue(state["timed_out"])
            self.assertEqual(state["reason"],"repository")
        with patch.object(p.time,"time",return_value=NOW+8*86400),patch.object(p,"STAMP",stamp),patch.object(p,"ROOT",self.root),patch.object(p,"target"), \
             patch.object(p,"restic",side_effect=[b'{"id":"expected"}',
             b'{"message_type":"summary","snapshot_id":"new","total_files_processed":3}',b'']) as cmd:
            self.assertTrue(p.backup()["ok"])
            self.assertTrue(p.backup()["scheduled"])
            self.assertEqual(cmd.call_count,3)

    def test_scheduled_failure_uses_separate_local_state(self):
        stamp = self.root/"backup.json"
        def success():
            self.write("local.json",dict(ok=True,completed=NOW))
        with patch.object(p,"STAMP",stamp),patch.object(p,"ROOT",self.root), \
             patch.object(p,"target",side_effect=ValueError("wrong_drive")), \
             patch.object(p,"local_backup",side_effect=success) as local:
            with self.assertRaises(ValueError):
                p.backup(fallback=True)
        local.assert_called_once()
        state = {h["name"]:h["state"] for h in self.view()["health"]}
        self.assertEqual(state["Encrypted backup"],"error")
        self.assertEqual(state["Local fallback"],"ok")
        self.assertEqual(self.view()["backupError"],"drive")

    def test_local_repo_is_pinned(self):
        (self.root/"local.id").write_text("expected")
        (self.root/"local-restic").mkdir()
        (self.root/"recovery.key").write_text("fixture")
        with patch.object(p,"ROOT",self.root),patch.object(p,"KEY",self.root/"recovery.key"), \
             patch.object(p.shutil,"disk_usage") as usage,patch.object(p,"invoke") as run:
            usage.return_value.free=100*1024**3
            run.return_value=b'{"id":"other"}'
            with self.assertRaises(ValueError):
                p.local_backup()
            run.assert_called_once_with(self.root/"local-restic","cat","config")
