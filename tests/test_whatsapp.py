"""WhatsApp's unread chats are all found, and a gap against WhatsApp's own count is reported (log item 1)."""
from jarvis.mac import whatsapp as wa


def test_every_kind_of_unread_chat_is_found(tmp_path):
    db = wa.make_sample(tmp_path / "wa")
    got = wa.unread(20, db)
    names = [c["chat"] for c in got]
    assert names[0] == "Priya Shah"                                  # people first, newest first
    assert "Sam's Mum" in names                                      # marked unread (stored as -1)
    assert "Dev Patel" in names                                      # newer address type and session type
    assert "The Family" in names and names.index("The Family") > names.index("Dev Patel")   # groups after people
    assert "Daily Deals Channel" not in names and "" not in names    # channels and status updates left out
    mum = next(c for c in got if c["chat"] == "Sam's Mum")
    assert mum.get("marked_unread") and mum["unread"] == 1


def test_a_gap_against_whatsapps_own_badge_is_said_not_hidden(tmp_path):
    db = wa.make_sample(tmp_path / "wa")
    r = wa.report(20, db, badge=14)
    assert r["whatsapp_badge"] == 14 and r["unread_messages"] < 14 and "syncing" in r["note"]
    assert "newest_message" in r["data"] and "updated" in r["data"]
    ok = wa.report(20, db, badge=r["unread_messages"])
    assert "note" not in ok
