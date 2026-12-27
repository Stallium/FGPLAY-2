import Foundation

/// The same tiny game packed with 7-Zip in the ways a .7z can be made:
///
///     Aventura/Game.ini                  Title=Aventura ñandú
///     Aventura/Data/Scripts.rxdata       "RGSS " 4,000 times
///     Aventura/Audio/Canción ÁÉÍ.ogg     "canción"
///     Aventura/vacio.txt                 (empty)
enum SevenZipFixtures {
    static let lzma2 = data("""
        N3q8ryccAASzCm04ZQEAAAAAAAAjAAAAAAAAAE1MS9jgTl0AfV0AMZhKIOGwA0DMZCAJLuO7eQ2GmnIzz3pATmdThU+BusKvgCaA
        YpYW+BYuM6VZtRhwW71Inb7guD6+Bn9vEUsz2NsvvcxtPhfXD2VzF9YPzFcNZ9bZhKEntBof/haPgX1BtgPF+hLdz2vMuTuHNigW
        sxOnjDkTJ3yXlmZLa4AAAACBMweuD9Uvw85WbCkfSB2Y9E1YhKP7NlY+c6kvfUMRF8vuBrJbInkdoGgxISrF2WOHdutmuovHq45F
        rboFWLBc96ISFpKOgxuI2rpHYN6XuKjUEAzHOq2T/CGiVxoHQ3ERaM+ZCXY5WhJgeZDs5rdDO3Nh9TxbUWTobLqzXO+5GMMPbYkF
        2OZhLTT0pz+XSseTszC4P55YPmhJOSi+sK9FAJA+GFaT4rdS5bNyfKW9oQjypA8mlO3kkSrcUnUFpTb7j4Oh8bXTApFl+vfjds1E
        SPuMKoqmWNh9A7kcAAAXBoCFAQmA4AAHCwEAASMDAQEFXQAQAAAMgbIKAYdGLDcAAA==
        """)

    static let lzma = data("""
        N3q8ryccAARelGr0WgEAAAAAAAAiAAAAAAAAAEb5MvgAMZhKIOGwA0DMZCAJLuO7eQ2GmnIzz3pATmdThU+BusKvgCaAYpYW+BYu
        M6VZtRhwW71Inb7guD6+Bn9vEUsz2NsvvcxtPhfXD2VzF9YPzFcNZ9bZhKEntBof/haPgX1BtgPF+hLdz2vMuTuHNigWsxOnjDkT
        J3yXlmZLa4AAAIEzB64P1RMCUUIV9rOJxOH56FJiv/SM8T3aml1NC3tlKjfvxd7ujLucp0vqJPIJuPJ+QY5tel9RMPMkbcQZ8erM
        ot0KjIK7t21S5ZDU1ofE/XRD0LQVCRzLJcps+kBdOdrndH/KHcuRO61m9RQKEVEvc4EvmMuQ5iYGn2zkI5tahcC3Nh/rguXH48VF
        wLN6PpQ+7u9uCknoTsXNiXuDVgMOW6Krb7mplp8UX8ResO8SJpB9mlA5owq7cjv6XbUFglkKh6YkJrczgTGGWAwYkGNOYYJ+PWcN
        AAAAFwZ+AQmA3AAHCwEAASMDAQEFXQAQAAAMgbIKAWPoFAwAAA==
        """)

    static let ppmd = data("""
        N3q8ryccAATQau2GJwEAAAAAAAAiAAAAAAAAACS3tssAYvyX4AWW6Coef44Go20mAgAAAAAAAARb3Lpql2EJGeIM2tDHPl1I+zV8
        UJqroEREpZ8L6gdY4VoKoTGNGX5Q/nz5x+Iuxwvv8AAAAIEzB64P0oDrvUDAkNNDxSosbpydSzOxr/bgMiV0PYSRB/+4aT4/NBVj
        gDicXUtCnXEskMFNMsfkJHy23y16zgyZHm7D9h7GdGZr+AwhXv0hx8Mv5kql7MVDEviVDyqMqD8zg2cYrdvaYiuuw+vsndWpCqrj
        6Stnx5g1vTKj0VHBILlC3XbDp+W1gOZDUuDJVJobdpGVp8JePr5U+XHjjv9d90NWuvuca+xOlWvLdEYBO+WqQWHNyvNY2g379wc4
        DExIY2hecL7qdrYJ5esAbhyvfdcY+IQeAAAAFwZLAQmA3AAHCwEAASMDAQEFXQAQAAAMgbIKAZmD9BoAAA==
        """)

    static let password = data("""
        N3q8ryccAATfEoAhjgEAAAAAAAAjAAAAAAAAAH8/16rFQSe3AMUpyxYHWTgL/Acxj8NLLGEvWAysAioZUY0Z31gDdW8+6X3Sjcb9
        oBcWOL6eA6YHxjaCw1TUZjmXg/zJtfCl/JcTz0IeH/IVi3D1bsjhBgeFdXzglvFCXIG4p/LRfAnICpXjRKNNP24oMC2jg9mSfc8R
        WXOSeJ+nbxB951F1XwNONE9vBOeFlpCOorcAAIEzB64P1TACNRZsJwHg+zElNuQfXPc5xZ1dr4b4s9hFnPtdeFaGAJE8Y4LOOF5l
        K7HzuGaiBAAv0IFj/o7udsofvvMGeysiz3NOzW4fWsEzTyOUkMyv3xkT5GlIlk3oPlEGpiu0ruRnORL546tFy0WwDMQyMvzxt6QT
        bBLlckgAJ01tbmDJCs34CYRr8beBn5YEzF1GCp1PO2PgtgchJBf5uhMsvd8n/1wt+06Gk/j+MHtjc4C876c7lYzU69I5jGoXBOfX
        nIpdxfOVHnKHgcOC9bqGnoZ5RFBAuxjPvrFqXBNQnqAlKxAcQPnc9h/UUxxM24ukq/BBUAAAABcGgJABCYD+AAcLAQABIwMBAQVd
        ABAAAAyB0goBMYBjjAAA
        """)

    static let hiddenNames = data("""
        N3q8ryccAASRmkGnkAEAAAAAAAA/AAAAAAAAAJ7frCWpyy1rhsUBVQ3j4dkqxX0F5azGcJPGeoZhxCd0z8xVSqD1meQM53BdkPt1
        HeD8s+fiRVx9amhN+f58zx+m/fvOmEBS0ljRN6cuFmvDWXcQLMkAhrlXGptQd8Wp466FdS9Gu7ccK02PUnWtkMeVaw+vMAB/X0EK
        Mhr26/5n8u/lcVBThoECYEeG10Tv+jf++fbLOMnXFJMu+1unn9KfqGisO5S6Zh/f7rgcVvIbWdmhJWDxFdwZav6Ul2g0hR7jKJwp
        qxQ3Fiw8HZBKf+EfXixpgavHzEZeAx7r9AT9GlhFWZSbWWF+7ebXYnb5QEfFVw23xM5Qz4eKq41G5mtD+hZVnqoV9ys8I2Xexerf
        4RU/hM5Xr81t/hkc32w2O2+8msEWD1547sB4dvdZQHWpDHrLM8I/DCCTBvUwTjhKd9in19f5AamDda0a5z/V61odg5fch6ONGDhf
        jJJQ0oiaqxd/GXwixu2Gawt55ZQYLvfTrPwr/sUWYavvKDAectMV+lBX73tsTZVSHCPWJk5r8ocTFwaAkAEJgQAABwsBAAIkBvEH
        ARJTD0r/Jm4SQERVgaC7Q7Z3+NcjAwEBBV0AEAAAAQAMgP6B0goBo3nbBQAA
        """)

    static let link = data("""
        N3q8ryccAASxRMhhfwEAAAAAAAAjAAAAAAAAAP8bbnDgTmgAh10AMZhKIOGwA0DMZCAJLuO7eQ2GmnIzz3pATmdThU+BusKvgCaA
        YpYW+BYuM6VZtRhwW71Inb7guD6+Bn9vEUsz2NsvvcxtPhfXD2VzF9YPzFcNZ9bZhKEntBof/haPgX1BtgPF+hLdz2vMuTuHNigW
        sxOnjDkTJ3zh0MtVyc74CfwBLqH0hcTuAAAAgTMHrg/VL/yI1mwpH0gdmPRNWISp5wsGPxbGSpRVsLJBuUYGHtzpxkvuY4l3Sj+b
        BQ6sz+WJoY+iaQcFHFnEYISLYtUnPdgqIhw/kjv5ZsqqHKu51pzzYtHz+iAdwuB6jiBPff8bwuSm5zSxEmP4pZ0CBNfUzAidXq16
        FOl810ZMELK3jO3DWklC/joZfBtrJjfHOumM3kxuFwdSeDgfe6S2NGKzk4fmafGqhk8E1gDuvMf7VivlzIs92qnF3h+EtHcBNLAC
        NUakPgrBbYfZCx+9OcFnheD8g86TDaVdnpmAdpY7+aXSIHSKc5QAABcGgI8BCYDwAAcLAQABIwMBAQVdABAAAAyB3goBNeK1gAAA
        """)

    static let escaping = data("""
        N3q8ryccAATmibW4YAEAAAAAAAAjAAAAAAAAAPcuGnbgTl0AfV0AMZhKIOGwA0DMZCAJLuO7eQ2GmnIzz3pATmdThU+BusKvgCaA
        YpYW+BYuM6VZtRhwW71Inb7guD6+Bn9vEUsz2NsvvcxtPhfXD2VzF9YPzFcNZ9bZhKEntBof/haPgX1BtgPF+hLdz2vMuTuHNigW
        sxOnjDkTJ3yXlmZLa4AAAACBMweuD9Uvw85WbCkfSB2Y9E1YhKP7NlY+c6kvfUMRF8vuBrJbInkdoGgxISrF2WOHdutmuovHq45F
        rboMITMFeMNCEoWkpFAAOMhFRS9dH5g1h9bRpmdKOI+ZFxCsY8MR+6KSC34QEbNZYrsJlO/xTcEuTHSQZ40r99BDXgsjqR14d8cK
        aSImbrtW92xmBEnpNA5TU6kXRLkCCdaOXjSUycrT6hlrdjdDf2Oj7NHhJB32IeygfUtnFE/QlDV1RN3oQdq7WwRjfGC1bHNClpJh
        JZcjBXSjogAAFwaAhQEJgNsABwsBAAEjAwEBBV0AEAAADIGiCgFhjN+fAAA=
        """)

    private static func data(_ text: String) -> Data {
        Data(base64Encoded: text, options: .ignoreUnknownCharacters)!
    }
}
