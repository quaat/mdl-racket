#lang racket/base
;; Trusted content baseline for the C3 game-command image. Generated from
;; the clean mdlzork commit bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3,
;; the `patched_confusion` directory, with SHA-256 over each raw file.
;; These are the exact FLOAD sequence of zork-replay-profile. Version with
;; the source pin; never regenerate from a mutable runtime checkout.
(provide pinned-game-commit pinned-game-files)

(define pinned-game-commit "bdcd4a671b4707f7acad5a2e3aa3cc9f51bf19b3")
(define pinned-game-files
  '(("77loadall.mud" "389da842abe67e75523afb8e1ff1350f26375f5470b7dab167805f4a611e08aa")
    ("81prim.mud" "8d0e9365109f3583a7d232a60fb893e274bb6a9e225c826178dc38e026c6c571")
    ("77defs.mud" "566ebcc32be9b9226dd7cefd77a517583eebab80a03f452df39e13b85eed734e")
    ("77makstr.mud" "49ef04ce6c4c22c33c8e98b4ac5803f5ea5efb09d8a42050fb735d4722c004b5")
    ("81tell-repl.mud" "ea57d8d4bb468f799a4c0b7194fc45e8d59606468d61f52fbb46defc8f377e4b")
    ("77act1.mud" "fd1bde71f7d356ccd28c3fd73236e1d0ec2cb6a001d4be816a3d2011aecd0ee8")
    ("77act2.mud" "b1efdaa199be939d5bae046776563bb6b5ef8ca054c17f4ff0d75a74e35693bb")
    ("77act3.mud" "de4f6f15163ea99157ad0027cd815385e6f17d6d516384052ebe4cc35b133164")
    ("77rooms.mud" "e89337af98565292f84cfb10e9239924e99918325c9e1ac39b6bce692f5aff94")
    ("77patch.mud" "c13c86c87d59f6e18adb21ced26580ea6520a3af8f7121cd2ad703fb1879a924")
    ("77np.mud" "ac9ffe1b8c2418e6a1d03d64a812bfca73e856632493c6346b4ed633adcb2605")
    ("78melee.mud" "6b5fe49bdaceeb1e623d229f230bbae5e6f560b8298e3837d2deff9af29fb705")
    ("77dung.mud" "c103d4acfacf72deedc5f31cbd5bb165d8e5ec6536dfbf2bf6845d0933c5b01d")))
