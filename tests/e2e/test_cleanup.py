"""File > Clean Up Project by mouse: a file the project doesn't use is
offered (ticked) and goes to the Trash (here the test's own, under its
--prefs); a replaced sample is offered unticked; what plays stays."""

import os


def test_clean_up_moves_unused_files_to_the_trash(app, fixtures):
    app.cmd(f"load 0 {os.path.join(fixtures, 'kick.wav')}")
    project = app.state()["project_dir"]
    stray = os.path.join(project, "Samples", "Recorded", "Recording-7.wav")
    os.makedirs(os.path.dirname(stray), exist_ok=True)
    with open(stray, "wb") as f:
        f.write(b"\0" * 4096)
    app.click("File")
    app.click("Clean Up Project…")
    app.expect_item("clean up 1")
    app.expect_no_item("clean up 2")
    app.screenshot("cleanup")
    app.click("move to trash")
    assert not os.path.exists(stray)
    trash = os.path.join(app.tmp, "prefs", "Trash")
    assert os.listdir(trash) == ["Recording-7.wav"]
    assert os.path.exists(os.path.join(project, "Samples", "Imported", "kick.wav")), "what plays stays"
    app.expect_no_item("clean up 1")


def test_renderings_are_kept_outside_the_project(app, fixtures):
    """A warp's rendering goes to Pads' cache folder, not the project's, and
    follows the project when it is given a place."""
    cache = os.path.join(app.tmp, "prefs", "Cache")

    def renderings():
        return sorted(os.path.join(d, f) for d, _, fs in os.walk(cache) for f in fs if f.endswith(".wav"))

    app.cmd(f"load 0 {os.path.join(fixtures, 'kick.wav')}")
    app.cmd("warp 0 on beats 100")
    app.until(lambda st: st["pads"][0]["warp_ready"], frames=600, what="the warp rendered")
    before = renderings()
    assert len(before) == 1, before
    song = os.path.join(app.tmp, "Song.pads")
    app.cmd(f"save_as {song}")
    app.wait(20)
    app.until(lambda st: st["pads"][0]["warp_ready"], frames=600, what="the warp ready after saving")
    after = renderings()
    assert len(after) == 1 and "Song " in after[0] and os.path.basename(after[0]) == os.path.basename(before[0]), after
    assert os.path.exists(os.path.join(song, "project.fire")) and not os.path.exists(os.path.join(song, "cache")), os.listdir(song)
