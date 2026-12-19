import unittest

from android_certificate import extract


class CertificateOutputTest(unittest.TestCase):
    def test_actual_build_tools_37_v2_output(self):
        # Captured from the verified candidate and public v0.1.16 APK reports.
        fingerprint = '26f15d623f986dfcbf7eefdba4a7e8ae3ba6f86b08e9418d548f3950b6724ae3'
        output = (f'V2 Signer: certificate SHA-256 digest: {fingerprint}\n'
                  'V2 Signer: public key SHA-256 digest: '
                  '1d3a17d70073b7dc79b23e2ee35a3cc0fdfe79e09c0cf16174300255df4cc076\n')
        self.assertEqual(extract(output), fingerprint)

    def test_legacy_signer(self):
        self.assertEqual(extract(f"Signer #1 certificate SHA-256 digest: {'a' * 64}\n"), 'a' * 64)

    def test_build_tools_37_repeated_sdk_ranges(self):
        output = '\n'.join(
            f"Signer (minSdkVersion={low}, maxSdkVersion={high}) certificate SHA-256 digest: {'a' * 64}"
            for low, high in [(24, 27), (28, 32), (33, 2147483647)]
        )
        self.assertEqual(extract(output), 'a' * 64)

    def test_mixed_formats_and_case(self):
        output = (f"Signer #1 certificate SHA-256 digest: {'a' * 64}\n"
                  f"Signer (minSdkVersion=33 (dev release=true), maxSdkVersion=34) certificate SHA-256 digest: {'A' * 64}\n")
        self.assertEqual(extract(output), 'a' * 64)

    def test_missing_fingerprint_is_not_success(self):
        with self.assertRaises(ValueError):
            extract('Verified using v3 scheme (APK Signature Scheme v3): true\n')

    def test_distinct_sdk_signers_are_rejected(self):
        with self.assertRaises(ValueError):
            extract(f"Signer (minSdkVersion=28, maxSdkVersion=32) certificate SHA-256 digest: {'a' * 64}\n"
                    f"Signer (minSdkVersion=33, maxSdkVersion=2147483647) certificate SHA-256 digest: {'b' * 64}\n")

    def test_multiple_legacy_signers_are_rejected(self):
        with self.assertRaises(ValueError):
            extract(f"Signer #1 certificate SHA-256 digest: {'a' * 64}\n"
                    f"Signer #2 certificate SHA-256 digest: {'b' * 64}\n")


if __name__ == '__main__':
    unittest.main()
