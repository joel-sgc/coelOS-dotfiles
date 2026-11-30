# Our fixes to quickshare-direct's library (core_lib), in order. See README.md.
[
  ./safe-filenames.patch # SECURITY: don't drop without checking upstream
  ./phone-plaintext-link.patch # sending to a phone
  ./send-confirmation.patch # a rejected send isn't "done"
]
