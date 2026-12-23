import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent.parent / "smartmeter"))
import AusleseSkript as sm  # noqa: E402

# Öffentliches Beispiel aus dem EVN-Folder zur Kundenschnittstelle (218_12), Schlüssel ebenso
KEY = bytes.fromhex("36C66639E48A8CA4D6BC8B282A793BBB")
TELEGRAM = bytes.fromhex(
    "68FAFA6853FF000167DB084B464D675000000981F8200000002388D5AB4F97515AAFC6B88D2F85DAA7A0E3C0C40D004535C397C9D"
    "037AB7DBDA329107615444894A1A0DD7E85F02D496CECD3FF46AF5FB3C9229CFE8F3EE4606AB2E1F409F36AAD2E50900A4396FC6C2E"
    "083F373233A69616950758BFC7D63A9E9B6E99E21B2CBC2B934772CA51FD4D69830711CAB1F8CFF25F0A329337CBA51904F0CA"
    "ED88D61968743C8454BA922EB00038182C22FE316D16F2A9F544D6F75D51A4E92A1C4EF8AB19A2B7FEAA32D0726C0ED80229AE6C"
    "0F7621A4209251ACE2B2BC66FF0327A653BB686C756BE033C7A281F1D2A7E1FA31C3983E15F8FD16CC5787E6F517166814146853F"
    "F110167419A3CFDA44BE438C96F0E38BF83D98316")


class SmartmeterTest(unittest.TestCase):
    def test_evn_example(self):
        self.assertEqual(len(TELEGRAM), sm.TELEGRAM_BYTES)
        values = sm.parse(sm.decrypt(TELEGRAM, KEY))
        self.assertEqual(values, {
            "WirkenergieBezug": 12.937, "WirkenergieLieferung": 0.0,
            "WirkleistungBezug": 0, "WirkleistungLieferung": 0, "Wirkleistunggesamt": 0,
            "SpannungL1": 233.7, "SpannungL2": 0.0, "SpannungL3": 0.0,
            "StromL1": 0.0, "StromL2": 0.0, "StromL3": 0.0, "Leistungsfaktor": 1.0,
        })

    def test_every_flipped_byte_is_rejected(self):
        for i in range(256):
            broken = bytearray(TELEGRAM)
            broken[i] ^= 0x01
            with self.subTest(byte=i), self.assertRaises(sm.TelegramError):
                sm.parse(sm.decrypt(bytes(broken), KEY))

    def test_short_or_shifted_data_is_rejected(self):
        for data in (b"", TELEGRAM[:1], TELEGRAM[:27], TELEGRAM[:200], TELEGRAM[100:] + TELEGRAM[:100]):
            with self.subTest(length=len(data)), self.assertRaises(sm.TelegramError):
                sm.decrypt(data, KEY)

    def test_wrong_key_is_rejected(self):
        with self.assertRaises(sm.TelegramError):
            sm.decrypt(TELEGRAM, bytes(16))


if __name__ == "__main__":
    unittest.main()
