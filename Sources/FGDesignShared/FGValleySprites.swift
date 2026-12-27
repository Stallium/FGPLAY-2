// Written by Scripts/brand/valley/export.py; do not edit.
import CoreGraphics

/// Every drawing of the valley, with its size in drawing pixels.
enum FGSprite: String, CaseIterable {
    case panoramaDay = "FGValleyPanoramaDay"
    case meadowDay = "FGValleyMeadowDay"
    case meadowEdgeDay = "FGValleyMeadowEdgeDay"
    case soilDay = "FGValleySoilDay"
    case soilEdgeDay = "FGValleySoilEdgeDay"
    case pineTallDay = "FGValleyPineTallDay"
    case pineDay = "FGValleyPineDay"
    case pineSmallDay = "FGValleyPineSmallDay"
    case treeDay = "FGValleyTreeDay"
    case bushDay = "FGValleyBushDay"
    case tuftDay = "FGValleyTuftDay"
    case tuftSmallDay = "FGValleyTuftSmallDay"
    case pathDay = "FGValleyPathDay"
    case smokeDay = "FGValleySmokeDay"
    case windowDay = "FGValleyWindowDay"
    case panoramaDusk = "FGValleyPanoramaDusk"
    case meadowDusk = "FGValleyMeadowDusk"
    case meadowEdgeDusk = "FGValleyMeadowEdgeDusk"
    case soilDusk = "FGValleySoilDusk"
    case soilEdgeDusk = "FGValleySoilEdgeDusk"
    case pineTallDusk = "FGValleyPineTallDusk"
    case pineDusk = "FGValleyPineDusk"
    case pineSmallDusk = "FGValleyPineSmallDusk"
    case treeDusk = "FGValleyTreeDusk"
    case bushDusk = "FGValleyBushDusk"
    case tuftDusk = "FGValleyTuftDusk"
    case tuftSmallDusk = "FGValleyTuftSmallDusk"
    case pathDusk = "FGValleyPathDusk"
    case smokeDusk = "FGValleySmokeDusk"
    case windowDusk = "FGValleyWindowDusk"
    case panoramaNight = "FGValleyPanoramaNight"
    case meadowNight = "FGValleyMeadowNight"
    case meadowEdgeNight = "FGValleyMeadowEdgeNight"
    case soilNight = "FGValleySoilNight"
    case soilEdgeNight = "FGValleySoilEdgeNight"
    case pineTallNight = "FGValleyPineTallNight"
    case pineNight = "FGValleyPineNight"
    case pineSmallNight = "FGValleyPineSmallNight"
    case treeNight = "FGValleyTreeNight"
    case bushNight = "FGValleyBushNight"
    case tuftNight = "FGValleyTuftNight"
    case tuftSmallNight = "FGValleyTuftSmallNight"
    case pathNight = "FGValleyPathNight"
    case smokeNight = "FGValleySmokeNight"
    case windowNight = "FGValleyWindowNight"
    case houseDay = "FGValleyHouseDay"
    case houseNight = "FGValleyHouseNight"
    case fence = "FGValleyFence"
    case fenceNight = "FGValleyFenceNight"
    case hero = "FGValleyHero"
    case critter = "FGValleyCritter"
    case critterBlink = "FGValleyCritterBlink"
    case tvSmall = "FGValleyTVSmall"
    case tvMedium = "FGValleyTVMedium"
    case tvLarge = "FGValleyTVLarge"
    case signpost = "FGValleySignpost"
    case lantern = "FGValleyLantern"
    case fossil = "FGValleyFossil"
    case bone = "FGValleyBone"
    case crystal = "FGValleyCrystal"
    case crystalPink = "FGValleyCrystalPink"
    case root = "FGValleyRoot"
    case rootSmall = "FGValleyRootSmall"
    case stone = "FGValleyStone"
    case stoneSmall = "FGValleyStoneSmall"
    case stump = "FGValleyStump"
    case awning = "FGValleyAwning"
    case shelf = "FGValleyShelf"
    case plank = "FGValleyPlank"
    case counter = "FGValleyCounter"
    case boards = "FGValleyBoards"
    case fire = "FGValleyFire"
    case tent = "FGValleyTent"
    case wallpaper = "FGValleyWallpaper"
    case wainscot = "FGValleyWainscot"
    case floor = "FGValleyFloor"
    case lamp = "FGValleyLamp"
    case rug = "FGValleyRug"
    case dresser = "FGValleyDresser"
    case console = "FGValleyConsole"
    case plant = "FGValleyPlant"
    case frameCritter = "FGValleyFrameCritter"
    case frameValley = "FGValleyFrameValley"
    case roomWallDay = "FGValleyRoomWallDay"
    case roomSkirtingDay = "FGValleyRoomSkirtingDay"
    case roomFloorDay = "FGValleyRoomFloorDay"
    case roomWindowDay = "FGValleyRoomWindowDay"
    case roomEdgeDay = "FGValleyRoomEdgeDay"
    case roomBackDay = "FGValleyRoomBackDay"
    case roomWallDusk = "FGValleyRoomWallDusk"
    case roomSkirtingDusk = "FGValleyRoomSkirtingDusk"
    case roomFloorDusk = "FGValleyRoomFloorDusk"
    case roomWindowDusk = "FGValleyRoomWindowDusk"
    case roomEdgeDusk = "FGValleyRoomEdgeDusk"
    case roomBackDusk = "FGValleyRoomBackDusk"
    case roomWallNight = "FGValleyRoomWallNight"
    case roomSkirtingNight = "FGValleyRoomSkirtingNight"
    case roomFloorNight = "FGValleyRoomFloorNight"
    case roomWindowNight = "FGValleyRoomWindowNight"
    case roomEdgeNight = "FGValleyRoomEdgeNight"
    case roomBackNight = "FGValleyRoomBackNight"
    case roomBed = "FGValleyRoomBed"
    case roomRug = "FGValleyRoomRug"
    case roomDrawers = "FGValleyRoomDrawers"
    case roomPost = "FGValleyRoomPost"
    case roomShelf = "FGValleyRoomShelf"
    case roomStandSmall = "FGValleyRoomStandSmall"
    case roomStandMedium = "FGValleyRoomStandMedium"
    case roomStandLarge = "FGValleyRoomStandLarge"
    case roomBedNight = "FGValleyRoomBedNight"
    case roomRugNight = "FGValleyRoomRugNight"
    case roomDrawersNight = "FGValleyRoomDrawersNight"
    case roomPostNight = "FGValleyRoomPostNight"
    case roomShelfNight = "FGValleyRoomShelfNight"
    case roomStandSmallNight = "FGValleyRoomStandSmallNight"
    case roomStandMediumNight = "FGValleyRoomStandMediumNight"
    case roomStandLargeNight = "FGValleyRoomStandLargeNight"
    case roomLights1 = "FGValleyRoomLights1"
    case roomLights2 = "FGValleyRoomLights2"
    case roomLights3 = "FGValleyRoomLights3"
    case roomLava1 = "FGValleyRoomLava1"
    case roomLava2 = "FGValleyRoomLava2"
    case roomLava3 = "FGValleyRoomLava3"
    case roomLava4 = "FGValleyRoomLava4"
    case roomEyesOpen = "FGValleyRoomEyesOpen"
    case roomEyesShut = "FGValleyRoomEyesShut"
    case roomEyesSide = "FGValleyRoomEyesSide"
    case roomPosterGiant = "FGValleyRoomPosterGiant"
    case roomPosterRocket = "FGValleyRoomPosterRocket"
    case roomPosterPad = "FGValleyRoomPosterPad"
    case roomMap = "FGValleyRoomMap"
    case roomLamp = "FGValleyRoomLamp"
    case roomSnack = "FGValleyRoomSnack"
    case roomCases = "FGValleyRoomCases"
    case roomPot = "FGValleyRoomPot"
    case roomSkate = "FGValleyRoomSkate"
    case roomCar = "FGValleyRoomCar"
    case roomSpare = "FGValleyRoomSpare"
    case roomBag = "FGValleyRoomBag"
    case roomShade = "FGValleyRoomShade"
    case roomLight = "FGValleyRoomLight"
    case roomBooks1 = "FGValleyRoomBooks1"
    case roomBooks2 = "FGValleyRoomBooks2"
    case roomBooks3 = "FGValleyRoomBooks3"
    case roomBooks4 = "FGValleyRoomBooks4"
    case roomRobot = "FGValleyRoomRobot"
    case roomGlobe = "FGValleyRoomGlobe"
    case roomCactus = "FGValleyRoomCactus"
    case roomCup = "FGValleyRoomCup"
    case roomDino = "FGValleyRoomDino"
    case roomSnowGlobe = "FGValleyRoomSnowGlobe"
    case roomPennant = "FGValleyRoomPennant"
    case roomSnapshot = "FGValleyRoomSnapshot"
    case roomClip = "FGValleyRoomClip"
    case roomSlate = "FGValleyRoomSlate"
    case roomBookPile = "FGValleyRoomBookPile"
    case roomBunting = "FGValleyRoomBunting"
    case roomFront = "FGValleyRoomFront"
    case roomBoards = "FGValleyRoomBoards"
    case arcadeWallDay = "FGValleyArcadeWallDay"
    case arcadeRailDay = "FGValleyArcadeRailDay"
    case arcadePanelDay = "FGValleyArcadePanelDay"
    case arcadeCarpetDay = "FGValleyArcadeCarpetDay"
    case arcadeWindowDay = "FGValleyArcadeWindowDay"
    case arcadeEdgeDay = "FGValleyArcadeEdgeDay"
    case arcadeBackDay = "FGValleyArcadeBackDay"
    case arcadeWallDusk = "FGValleyArcadeWallDusk"
    case arcadeRailDusk = "FGValleyArcadeRailDusk"
    case arcadePanelDusk = "FGValleyArcadePanelDusk"
    case arcadeCarpetDusk = "FGValleyArcadeCarpetDusk"
    case arcadeWindowDusk = "FGValleyArcadeWindowDusk"
    case arcadeEdgeDusk = "FGValleyArcadeEdgeDusk"
    case arcadeBackDusk = "FGValleyArcadeBackDusk"
    case arcadeWallNight = "FGValleyArcadeWallNight"
    case arcadeRailNight = "FGValleyArcadeRailNight"
    case arcadePanelNight = "FGValleyArcadePanelNight"
    case arcadeCarpetNight = "FGValleyArcadeCarpetNight"
    case arcadeWindowNight = "FGValleyArcadeWindowNight"
    case arcadeEdgeNight = "FGValleyArcadeEdgeNight"
    case arcadeBackNight = "FGValleyArcadeBackNight"
    case arcadePost = "FGValleyArcadePost"
    case arcadeShelf = "FGValleyArcadeShelf"
    case arcadeStageSmall = "FGValleyArcadeStageSmall"
    case arcadeStageMedium = "FGValleyArcadeStageMedium"
    case arcadeStageLarge = "FGValleyArcadeStageLarge"
    case arcadeBicho = "FGValleyArcadeBicho"
    case arcadeComet = "FGValleyArcadeComet"
    case arcadeToast = "FGValleyArcadeToast"
    case arcadeClawCase = "FGValleyArcadeClawCase"
    case arcadePinball = "FGValleyArcadePinball"
    case arcadeHockey = "FGValleyArcadeHockey"
    case arcadePostNight = "FGValleyArcadePostNight"
    case arcadeShelfNight = "FGValleyArcadeShelfNight"
    case arcadeStageSmallNight = "FGValleyArcadeStageSmallNight"
    case arcadeStageMediumNight = "FGValleyArcadeStageMediumNight"
    case arcadeStageLargeNight = "FGValleyArcadeStageLargeNight"
    case arcadeBichoNight = "FGValleyArcadeBichoNight"
    case arcadeCometNight = "FGValleyArcadeCometNight"
    case arcadeToastNight = "FGValleyArcadeToastNight"
    case arcadeClawCaseNight = "FGValleyArcadeClawCaseNight"
    case arcadePinballNight = "FGValleyArcadePinballNight"
    case arcadeHockeyNight = "FGValleyArcadeHockeyNight"
    case arcadeScreenBicho1 = "FGValleyArcadeScreenBicho1"
    case arcadeScreenBicho2 = "FGValleyArcadeScreenBicho2"
    case arcadeScreenBicho3 = "FGValleyArcadeScreenBicho3"
    case arcadeScreenComet1 = "FGValleyArcadeScreenComet1"
    case arcadeScreenComet2 = "FGValleyArcadeScreenComet2"
    case arcadeScreenComet3 = "FGValleyArcadeScreenComet3"
    case arcadeScreenToast1 = "FGValleyArcadeScreenToast1"
    case arcadeScreenToast2 = "FGValleyArcadeScreenToast2"
    case arcadeScreenToast3 = "FGValleyArcadeScreenToast3"
    case arcadeSignOn = "FGValleyArcadeSignOn"
    case arcadeSignHalf = "FGValleyArcadeSignHalf"
    case arcadeSignOff = "FGValleyArcadeSignOff"
    case arcadeBulbs1 = "FGValleyArcadeBulbs1"
    case arcadeBulbs2 = "FGValleyArcadeBulbs2"
    case arcadeBulbs3 = "FGValleyArcadeBulbs3"
    case arcadeBall1 = "FGValleyArcadeBall1"
    case arcadeBall2 = "FGValleyArcadeBall2"
    case arcadeClaw1 = "FGValleyArcadeClaw1"
    case arcadeClaw2 = "FGValleyArcadeClaw2"
    case arcadeClaw3 = "FGValleyArcadeClaw3"
    case arcadeClaw4 = "FGValleyArcadeClaw4"
    case arcadeClaw5 = "FGValleyArcadeClaw5"
    case arcadeClaw6 = "FGValleyArcadeClaw6"
    case arcadeStool = "FGValleyArcadeStool"
    case arcadeSoda = "FGValleyArcadeSoda"
    case arcadeTickets = "FGValleyArcadeTickets"
    case arcadeCoins = "FGValleyArcadeCoins"
    case arcadeShade = "FGValleyArcadeShade"
    case arcadeLight = "FGValleyArcadeLight"
    case arcadePlush1 = "FGValleyArcadePlush1"
    case arcadePlush2 = "FGValleyArcadePlush2"
    case arcadePlush3 = "FGValleyArcadePlush3"
    case arcadePlush4 = "FGValleyArcadePlush4"
    case arcadePlushStar = "FGValleyArcadePlushStar"
    case arcadeCapsules = "FGValleyArcadeCapsules"
    case arcadeGumballs = "FGValleyArcadeGumballs"
    case arcadeYoyo = "FGValleyArcadeYoyo"
    case arcadeDuck = "FGValleyArcadeDuck"
    case arcadeSpring = "FGValleyArcadeSpring"
    case arcadeKeyring = "FGValleyArcadeKeyring"
    case arcadeTokens = "FGValleyArcadeTokens"
    case arcadeBox1 = "FGValleyArcadeBox1"
    case arcadeBox2 = "FGValleyArcadeBox2"
    case arcadeArrow = "FGValleyArcadeArrow"
    case arcadeNeonStar = "FGValleyArcadeNeonStar"
    case arcadeBulb = "FGValleyArcadeBulb"
    case arcadeLightbox = "FGValleyArcadeLightbox"
    case arcadePodium = "FGValleyArcadePodium"
    case arcadeAwning = "FGValleyArcadeAwning"
    case arcadeFront = "FGValleyArcadeFront"
    case arcadeBoards = "FGValleyArcadeBoards"
    case skyOrbDay = "FGValleySkyOrbDay"
    case skyCloudSmallDay = "FGValleySkyCloudSmallDay"
    case skyCloudMediumDay = "FGValleySkyCloudMediumDay"
    case skyCloudLargeDay = "FGValleySkyCloudLargeDay"
    case skyOrbDusk = "FGValleySkyOrbDusk"
    case skyCloudSmallDusk = "FGValleySkyCloudSmallDusk"
    case skyCloudMediumDusk = "FGValleySkyCloudMediumDusk"
    case skyCloudLargeDusk = "FGValleySkyCloudLargeDusk"
    case skyOrbNight = "FGValleySkyOrbNight"
    case skyCloudSmallNight = "FGValleySkyCloudSmallNight"
    case skyCloudMediumNight = "FGValleySkyCloudMediumNight"
    case skyCloudLargeNight = "FGValleySkyCloudLargeNight"
    case beachSeaDay = "FGValleyBeachSeaDay"
    case beachShallowsDay = "FGValleyBeachShallowsDay"
    case beachSandDay = "FGValleyBeachSandDay"
    case beachWetDay = "FGValleyBeachWetDay"
    case beachFoam1Day = "FGValleyBeachFoam1Day"
    case beachFoam2Day = "FGValleyBeachFoam2Day"
    case beachFoam3Day = "FGValleyBeachFoam3Day"
    case beachEdgeDay = "FGValleyBeachEdgeDay"
    case beachSeaDusk = "FGValleyBeachSeaDusk"
    case beachShallowsDusk = "FGValleyBeachShallowsDusk"
    case beachSandDusk = "FGValleyBeachSandDusk"
    case beachWetDusk = "FGValleyBeachWetDusk"
    case beachFoam1Dusk = "FGValleyBeachFoam1Dusk"
    case beachFoam2Dusk = "FGValleyBeachFoam2Dusk"
    case beachFoam3Dusk = "FGValleyBeachFoam3Dusk"
    case beachEdgeDusk = "FGValleyBeachEdgeDusk"
    case beachSeaNight = "FGValleyBeachSeaNight"
    case beachShallowsNight = "FGValleyBeachShallowsNight"
    case beachSandNight = "FGValleyBeachSandNight"
    case beachWetNight = "FGValleyBeachWetNight"
    case beachFoam1Night = "FGValleyBeachFoam1Night"
    case beachFoam2Night = "FGValleyBeachFoam2Night"
    case beachFoam3Night = "FGValleyBeachFoam3Night"
    case beachEdgeNight = "FGValleyBeachEdgeNight"
    case beachPalmTallDay = "FGValleyBeachPalmTallDay"
    case beachPalmTallDusk = "FGValleyBeachPalmTallDusk"
    case beachPalmTallNight = "FGValleyBeachPalmTallNight"
    case beachPalmSmallDay = "FGValleyBeachPalmSmallDay"
    case beachPalmSmallDusk = "FGValleyBeachPalmSmallDusk"
    case beachPalmSmallNight = "FGValleyBeachPalmSmallNight"
    case beachIslandDay = "FGValleyBeachIslandDay"
    case beachIslandDusk = "FGValleyBeachIslandDusk"
    case beachIslandNight = "FGValleyBeachIslandNight"
    case beachCastleDay = "FGValleyBeachCastleDay"
    case beachCastleDusk = "FGValleyBeachCastleDusk"
    case beachCastleNight = "FGValleyBeachCastleNight"
    case beachParasolDay = "FGValleyBeachParasolDay"
    case beachParasolDusk = "FGValleyBeachParasolDusk"
    case beachParasolNight = "FGValleyBeachParasolNight"
    case beachSurfDay = "FGValleyBeachSurfDay"
    case beachSurfDusk = "FGValleyBeachSurfDusk"
    case beachSurfNight = "FGValleyBeachSurfNight"
    case beachChairDay = "FGValleyBeachChairDay"
    case beachChairDusk = "FGValleyBeachChairDusk"
    case beachChairNight = "FGValleyBeachChairNight"
    case beachRaftSmall = "FGValleyBeachRaftSmall"
    case beachRaftSmallNight = "FGValleyBeachRaftSmallNight"
    case beachRaftMedium = "FGValleyBeachRaftMedium"
    case beachRaftMediumNight = "FGValleyBeachRaftMediumNight"
    case beachRaftLarge = "FGValleyBeachRaftLarge"
    case beachRaftLargeNight = "FGValleyBeachRaftLargeNight"
    case beachShelf = "FGValleyBeachShelf"
    case beachShelfNight = "FGValleyBeachShelfNight"
    case beachTuft = "FGValleyBeachTuft"
    case beachTuftNight = "FGValleyBeachTuftNight"
    case beachBeam1 = "FGValleyBeachBeam1"
    case beachBeam2 = "FGValleyBeachBeam2"
    case beachGull1 = "FGValleyBeachGull1"
    case beachGull2 = "FGValleyBeachGull2"
    case beachCrab1 = "FGValleyBeachCrab1"
    case beachCrab2 = "FGValleyBeachCrab2"
    case beachBall = "FGValleyBeachBall"
    case beachBucket = "FGValleyBeachBucket"
    case beachStar = "FGValleyBeachStar"
    case beachStarBig = "FGValleyBeachStarBig"
    case beachScallop = "FGValleyBeachScallop"
    case beachConch = "FGValleyBeachConch"
    case beachMessage = "FGValleyBeachMessage"
    case beachCoconut = "FGValleyBeachCoconut"
    case beachBuoy = "FGValleyBeachBuoy"
    case beachLighthouse = "FGValleyBeachLighthouse"
    case beachGoggles = "FGValleyBeachGoggles"
    case beachRing = "FGValleyBeachRing"
    case beachAnchor = "FGValleyBeachAnchor"
    case beachShades = "FGValleyBeachShades"
    case beachShip = "FGValleyBeachShip"
    case beachTreasure = "FGValleyBeachTreasure"
    case beachShade = "FGValleyBeachShade"
    case beachFloat = "FGValleyBeachFloat"
    case beachBoard = "FGValleyBeachBoard"
    case beachCrate = "FGValleyBeachCrate"
    case beachAwning = "FGValleyBeachAwning"
    case beachCounter = "FGValleyBeachCounter"
    case beachBoards = "FGValleyBeachBoards"
    case cabinWallDay = "FGValleyCabinWallDay"
    case cabinFloorDay = "FGValleyCabinFloorDay"
    case cabinFootingDay = "FGValleyCabinFootingDay"
    case cabinWindowDay = "FGValleyCabinWindowDay"
    case cabinIceDay = "FGValleyCabinIceDay"
    case cabinEdgeDay = "FGValleyCabinEdgeDay"
    case cabinWallDusk = "FGValleyCabinWallDusk"
    case cabinFloorDusk = "FGValleyCabinFloorDusk"
    case cabinFootingDusk = "FGValleyCabinFootingDusk"
    case cabinWindowDusk = "FGValleyCabinWindowDusk"
    case cabinIceDusk = "FGValleyCabinIceDusk"
    case cabinEdgeDusk = "FGValleyCabinEdgeDusk"
    case cabinWallNight = "FGValleyCabinWallNight"
    case cabinFloorNight = "FGValleyCabinFloorNight"
    case cabinFootingNight = "FGValleyCabinFootingNight"
    case cabinWindowNight = "FGValleyCabinWindowNight"
    case cabinIceNight = "FGValleyCabinIceNight"
    case cabinEdgeNight = "FGValleyCabinEdgeNight"
    case cabinHearth = "FGValleyCabinHearth"
    case cabinHearthNight = "FGValleyCabinHearthNight"
    case cabinChimney = "FGValleyCabinChimney"
    case cabinChimneyNight = "FGValleyCabinChimneyNight"
    case cabinSkis = "FGValleyCabinSkis"
    case cabinSkisNight = "FGValleyCabinSkisNight"
    case cabinWoodpile = "FGValleyCabinWoodpile"
    case cabinWoodpileNight = "FGValleyCabinWoodpileNight"
    case cabinArmchair = "FGValleyCabinArmchair"
    case cabinArmchairNight = "FGValleyCabinArmchairNight"
    case cabinRug = "FGValleyCabinRug"
    case cabinRugNight = "FGValleyCabinRugNight"
    case cabinClock = "FGValleyCabinClock"
    case cabinClockNight = "FGValleyCabinClockNight"
    case cabinBenchSmall = "FGValleyCabinBenchSmall"
    case cabinBenchSmallNight = "FGValleyCabinBenchSmallNight"
    case cabinBenchMedium = "FGValleyCabinBenchMedium"
    case cabinBenchMediumNight = "FGValleyCabinBenchMediumNight"
    case cabinBenchLarge = "FGValleyCabinBenchLarge"
    case cabinBenchLargeNight = "FGValleyCabinBenchLargeNight"
    case cabinShelf = "FGValleyCabinShelf"
    case cabinShelfNight = "FGValleyCabinShelfNight"
    case cabinSnow1 = "FGValleyCabinSnow1"
    case cabinSnow2 = "FGValleyCabinSnow2"
    case cabinSnow3 = "FGValleyCabinSnow3"
    case cabinSnow4 = "FGValleyCabinSnow4"
    case cabinSnow5 = "FGValleyCabinSnow5"
    case cabinFire1 = "FGValleyCabinFire1"
    case cabinFire2 = "FGValleyCabinFire2"
    case cabinFire3 = "FGValleyCabinFire3"
    case cabinFire4 = "FGValleyCabinFire4"
    case cabinPendulum1 = "FGValleyCabinPendulum1"
    case cabinPendulum2 = "FGValleyCabinPendulum2"
    case cabinPendulum3 = "FGValleyCabinPendulum3"
    case cabinCocoa = "FGValleyCabinCocoa"
    case cabinMittens = "FGValleyCabinMittens"
    case cabinSkate = "FGValleyCabinSkate"
    case cabinSnowman = "FGValleyCabinSnowman"
    case cabinGift = "FGValleyCabinGift"
    case cabinCone = "FGValleyCabinCone"
    case cabinSled = "FGValleyCabinSled"
    case cabinLantern = "FGValleyCabinLantern"
    case cabinGinger = "FGValleyCabinGinger"
    case cabinHat = "FGValleyCabinHat"
    case cabinOwl = "FGValleyCabinOwl"
    case cabinCrystal = "FGValleyCabinCrystal"
    case cabinCrystalBig = "FGValleyCabinCrystalBig"
    case cabinCrystalPink = "FGValleyCabinCrystalPink"
    case cabinFrozen = "FGValleyCabinFrozen"
    case cabinShade = "FGValleyCabinShade"
    case cabinBoard = "FGValleyCabinBoard"
    case cabinBlock = "FGValleyCabinBlock"
    case cabinAwning = "FGValleyCabinAwning"
    case cabinCounter = "FGValleyCabinCounter"
    case cabinBoards = "FGValleyCabinBoards"
    case campFarDay = "FGValleyCampFarDay"
    case campWoodsDay = "FGValleyCampWoodsDay"
    case campMeadowDay = "FGValleyCampMeadowDay"
    case campEarthDay = "FGValleyCampEarthDay"
    case campEdgeDay = "FGValleyCampEdgeDay"
    case campPineDay = "FGValleyCampPineDay"
    case campPineSmallDay = "FGValleyCampPineSmallDay"
    case campBushDay = "FGValleyCampBushDay"
    case campTuftDay = "FGValleyCampTuftDay"
    case campTentDay = "FGValleyCampTentDay"
    case campRingDay = "FGValleyCampRingDay"
    case campSeatDay = "FGValleyCampSeatDay"
    case campPackDay = "FGValleyCampPackDay"
    case campTelescopeDay = "FGValleyCampTelescopeDay"
    case campPostDay = "FGValleyCampPostDay"
    case campSlabSmallDay = "FGValleyCampSlabSmallDay"
    case campSlabMediumDay = "FGValleyCampSlabMediumDay"
    case campSlabLargeDay = "FGValleyCampSlabLargeDay"
    case campOwlDay = "FGValleyCampOwlDay"
    case campOwlAsleepDay = "FGValleyCampOwlAsleepDay"
    case campFarDusk = "FGValleyCampFarDusk"
    case campWoodsDusk = "FGValleyCampWoodsDusk"
    case campMeadowDusk = "FGValleyCampMeadowDusk"
    case campEarthDusk = "FGValleyCampEarthDusk"
    case campEdgeDusk = "FGValleyCampEdgeDusk"
    case campPineDusk = "FGValleyCampPineDusk"
    case campPineSmallDusk = "FGValleyCampPineSmallDusk"
    case campBushDusk = "FGValleyCampBushDusk"
    case campTuftDusk = "FGValleyCampTuftDusk"
    case campTentDusk = "FGValleyCampTentDusk"
    case campRingDusk = "FGValleyCampRingDusk"
    case campSeatDusk = "FGValleyCampSeatDusk"
    case campPackDusk = "FGValleyCampPackDusk"
    case campTelescopeDusk = "FGValleyCampTelescopeDusk"
    case campPostDusk = "FGValleyCampPostDusk"
    case campSlabSmallDusk = "FGValleyCampSlabSmallDusk"
    case campSlabMediumDusk = "FGValleyCampSlabMediumDusk"
    case campSlabLargeDusk = "FGValleyCampSlabLargeDusk"
    case campOwlDusk = "FGValleyCampOwlDusk"
    case campOwlAsleepDusk = "FGValleyCampOwlAsleepDusk"
    case campFarNight = "FGValleyCampFarNight"
    case campWoodsNight = "FGValleyCampWoodsNight"
    case campMeadowNight = "FGValleyCampMeadowNight"
    case campEarthNight = "FGValleyCampEarthNight"
    case campEdgeNight = "FGValleyCampEdgeNight"
    case campPineNight = "FGValleyCampPineNight"
    case campPineSmallNight = "FGValleyCampPineSmallNight"
    case campBushNight = "FGValleyCampBushNight"
    case campTuftNight = "FGValleyCampTuftNight"
    case campTentNight = "FGValleyCampTentNight"
    case campRingNight = "FGValleyCampRingNight"
    case campSeatNight = "FGValleyCampSeatNight"
    case campPackNight = "FGValleyCampPackNight"
    case campTelescopeNight = "FGValleyCampTelescopeNight"
    case campPostNight = "FGValleyCampPostNight"
    case campSlabSmallNight = "FGValleyCampSlabSmallNight"
    case campSlabMediumNight = "FGValleyCampSlabMediumNight"
    case campSlabLargeNight = "FGValleyCampSlabLargeNight"
    case campOwlNight = "FGValleyCampOwlNight"
    case campOwlAsleepNight = "FGValleyCampOwlAsleepNight"
    case campFire1 = "FGValleyCampFire1"
    case campFire2 = "FGValleyCampFire2"
    case campFire3 = "FGValleyCampFire3"
    case campFire4 = "FGValleyCampFire4"
    case campFlies1 = "FGValleyCampFlies1"
    case campFlies2 = "FGValleyCampFlies2"
    case campFlies3 = "FGValleyCampFlies3"
    case campFlies4 = "FGValleyCampFlies4"
    case campWish1 = "FGValleyCampWish1"
    case campWish2 = "FGValleyCampWish2"
    case campWish3 = "FGValleyCampWish3"
    case campShelf = "FGValleyCampShelf"
    case campShelfNight = "FGValleyCampShelfNight"
    case campBoard = "FGValleyCampBoard"
    case campCounter = "FGValleyCampCounter"
    case campAwning = "FGValleyCampAwning"
    case campCrate = "FGValleyCampCrate"
    case campCanvas = "FGValleyCampCanvas"
    case campShade = "FGValleyCampShade"
    case campJar = "FGValleyCampJar"
    case campCompass = "FGValleyCampCompass"
    case campMap = "FGValleyCampMap"
    case campBoots = "FGValleyCampBoots"
    case campTorch = "FGValleyCampTorch"
    case campKettle = "FGValleyCampKettle"
    case campUkulele = "FGValleyCampUkulele"
    case campBinoculars = "FGValleyCampBinoculars"
    case campAcorn = "FGValleyCampAcorn"
    case campHedgehog = "FGValleyCampHedgehog"
    case campRadio = "FGValleyCampRadio"
    case campCanteen = "FGValleyCampCanteen"
    case campMushroom = "FGValleyCampMushroom"
    case campToadstool = "FGValleyCampToadstool"
    case campDen = "FGValleyCampDen"
    case roofFarDay = "FGValleyRoofFarDay"
    case roofNearDay = "FGValleyRoofNearDay"
    case roofBricksDay = "FGValleyRoofBricksDay"
    case roofEdgeDay = "FGValleyRoofEdgeDay"
    case roofTowerDay = "FGValleyRoofTowerDay"
    case roofTerraceDay = "FGValleyRoofTerraceDay"
    case roofParapetDay = "FGValleyRoofParapetDay"
    case roofTankDay = "FGValleyRoofTankDay"
    case roofAerialDay = "FGValleyRoofAerialDay"
    case roofCoolerDay = "FGValleyRoofCoolerDay"
    case roofChimneyDay = "FGValleyRoofChimneyDay"
    case roofJungleDay = "FGValleyRoofJungleDay"
    case roofPoleDay = "FGValleyRoofPoleDay"
    case roofClothes1Day = "FGValleyRoofClothes1Day"
    case roofClothes2Day = "FGValleyRoofClothes2Day"
    case roofClothes3Day = "FGValleyRoofClothes3Day"
    case roofFarDusk = "FGValleyRoofFarDusk"
    case roofNearDusk = "FGValleyRoofNearDusk"
    case roofBricksDusk = "FGValleyRoofBricksDusk"
    case roofEdgeDusk = "FGValleyRoofEdgeDusk"
    case roofTowerDusk = "FGValleyRoofTowerDusk"
    case roofTerraceDusk = "FGValleyRoofTerraceDusk"
    case roofParapetDusk = "FGValleyRoofParapetDusk"
    case roofTankDusk = "FGValleyRoofTankDusk"
    case roofAerialDusk = "FGValleyRoofAerialDusk"
    case roofCoolerDusk = "FGValleyRoofCoolerDusk"
    case roofChimneyDusk = "FGValleyRoofChimneyDusk"
    case roofJungleDusk = "FGValleyRoofJungleDusk"
    case roofPoleDusk = "FGValleyRoofPoleDusk"
    case roofClothes1Dusk = "FGValleyRoofClothes1Dusk"
    case roofClothes2Dusk = "FGValleyRoofClothes2Dusk"
    case roofClothes3Dusk = "FGValleyRoofClothes3Dusk"
    case roofFarNight = "FGValleyRoofFarNight"
    case roofNearNight = "FGValleyRoofNearNight"
    case roofBricksNight = "FGValleyRoofBricksNight"
    case roofEdgeNight = "FGValleyRoofEdgeNight"
    case roofTowerNight = "FGValleyRoofTowerNight"
    case roofTerraceNight = "FGValleyRoofTerraceNight"
    case roofParapetNight = "FGValleyRoofParapetNight"
    case roofTankNight = "FGValleyRoofTankNight"
    case roofAerialNight = "FGValleyRoofAerialNight"
    case roofCoolerNight = "FGValleyRoofCoolerNight"
    case roofChimneyNight = "FGValleyRoofChimneyNight"
    case roofJungleNight = "FGValleyRoofJungleNight"
    case roofPoleNight = "FGValleyRoofPoleNight"
    case roofClothes1Night = "FGValleyRoofClothes1Night"
    case roofClothes2Night = "FGValleyRoofClothes2Night"
    case roofClothes3Night = "FGValleyRoofClothes3Night"
    case roofPalletSmall = "FGValleyRoofPalletSmall"
    case roofPalletSmallNight = "FGValleyRoofPalletSmallNight"
    case roofPalletMedium = "FGValleyRoofPalletMedium"
    case roofPalletMediumNight = "FGValleyRoofPalletMediumNight"
    case roofPalletLarge = "FGValleyRoofPalletLarge"
    case roofPalletLargeNight = "FGValleyRoofPalletLargeNight"
    case roofNeonOn = "FGValleyRoofNeonOn"
    case roofNeonOff = "FGValleyRoofNeonOff"
    case roofCat1 = "FGValleyRoofCat1"
    case roofCat2 = "FGValleyRoofCat2"
    case roofCat3 = "FGValleyRoofCat3"
    case roofPane1 = "FGValleyRoofPane1"
    case roofPane2 = "FGValleyRoofPane2"
    case roofPane3 = "FGValleyRoofPane3"
    case roofPane4 = "FGValleyRoofPane4"
    case roofShelf = "FGValleyRoofShelf"
    case roofShelfNight = "FGValleyRoofShelfNight"
    case roofShade = "FGValleyRoofShade"
    case roofBoard = "FGValleyRoofBoard"
    case roofCounter = "FGValleyRoofCounter"
    case roofAwning = "FGValleyRoofAwning"
    case roofVent = "FGValleyRoofVent"
    case roofShutter = "FGValleyRoofShutter"
    case roofBulb = "FGValleyRoofBulb"
    case roofNumber = "FGValleyRoofNumber"
    case roofBasket = "FGValleyRoofBasket"
    case roofSconce = "FGValleyRoofSconce"
    case roofCactus = "FGValleyRoofCactus"
    case roofGeranium = "FGValleyRoofGeranium"
    case roofPigeon = "FGValleyRoofPigeon"
    case roofCan = "FGValleyRoofCan"
    case roofBirdhouse = "FGValleyRoofBirdhouse"
    case roofSkateboard = "FGValleyRoofSkateboard"
    case roofCone = "FGValleyRoofCone"
    case roofCoffee = "FGValleyRoofCoffee"
    case roofPizza = "FGValleyRoofPizza"
    case roofTaxi = "FGValleyRoofTaxi"
    case roofHeadphones = "FGValleyRoofHeadphones"
    case roofCamera = "FGValleyRoofCamera"
    case roofSkate = "FGValleyRoofSkate"
    case shipPlanetDay = "FGValleyShipPlanetDay"
    case shipMoonDay = "FGValleyShipMoonDay"
    case shipHullDay = "FGValleyShipHullDay"
    case shipEdgeDay = "FGValleyShipEdgeDay"
    case shipBulkheadDay = "FGValleyShipBulkheadDay"
    case shipCeilingDay = "FGValleyShipCeilingDay"
    case shipDeckDay = "FGValleyShipDeckDay"
    case shipRibDay = "FGValleyShipRibDay"
    case shipPlanetDusk = "FGValleyShipPlanetDusk"
    case shipMoonDusk = "FGValleyShipMoonDusk"
    case shipHullDusk = "FGValleyShipHullDusk"
    case shipEdgeDusk = "FGValleyShipEdgeDusk"
    case shipBulkheadDusk = "FGValleyShipBulkheadDusk"
    case shipCeilingDusk = "FGValleyShipCeilingDusk"
    case shipDeckDusk = "FGValleyShipDeckDusk"
    case shipRibDusk = "FGValleyShipRibDusk"
    case shipPlanetNight = "FGValleyShipPlanetNight"
    case shipMoonNight = "FGValleyShipMoonNight"
    case shipHullNight = "FGValleyShipHullNight"
    case shipEdgeNight = "FGValleyShipEdgeNight"
    case shipBulkheadNight = "FGValleyShipBulkheadNight"
    case shipCeilingNight = "FGValleyShipCeilingNight"
    case shipDeckNight = "FGValleyShipDeckNight"
    case shipRibNight = "FGValleyShipRibNight"
    case shipTube = "FGValleyShipTube"
    case shipTubeNight = "FGValleyShipTubeNight"
    case shipSuit = "FGValleyShipSuit"
    case shipSuitNight = "FGValleyShipSuitNight"
    case shipSeat = "FGValleyShipSeat"
    case shipSeatNight = "FGValleyShipSeatNight"
    case shipCrates = "FGValleyShipCrates"
    case shipCratesNight = "FGValleyShipCratesNight"
    case shipProjector = "FGValleyShipProjector"
    case shipProjectorNight = "FGValleyShipProjectorNight"
    case shipPodiumSmall = "FGValleyShipPodiumSmall"
    case shipPodiumSmallNight = "FGValleyShipPodiumSmallNight"
    case shipPodiumMedium = "FGValleyShipPodiumMedium"
    case shipPodiumMediumNight = "FGValleyShipPodiumMediumNight"
    case shipPodiumLarge = "FGValleyShipPodiumLarge"
    case shipPodiumLargeNight = "FGValleyShipPodiumLargeNight"
    case shipRack = "FGValleyShipRack"
    case shipRackNight = "FGValleyShipRackNight"
    case shipBubbles1 = "FGValleyShipBubbles1"
    case shipBubbles2 = "FGValleyShipBubbles2"
    case shipBubbles3 = "FGValleyShipBubbles3"
    case shipHologram1 = "FGValleyShipHologram1"
    case shipHologram2 = "FGValleyShipHologram2"
    case shipHologram3 = "FGValleyShipHologram3"
    case shipHologram4 = "FGValleyShipHologram4"
    case shipSweeper1 = "FGValleyShipSweeper1"
    case shipSweeper2 = "FGValleyShipSweeper2"
    case shipSweeper3 = "FGValleyShipSweeper3"
    case shipSweeper4 = "FGValleyShipSweeper4"
    case shipShuttle1 = "FGValleyShipShuttle1"
    case shipShuttle2 = "FGValleyShipShuttle2"
    case shipShade = "FGValleyShipShade"
    case shipBoard = "FGValleyShipBoard"
    case shipCounter = "FGValleyShipCounter"
    case shipSide = "FGValleyShipSide"
    case shipPad = "FGValleyShipPad"
    case shipLamp = "FGValleyShipLamp"
    case shipAwning = "FGValleyShipAwning"
    case shipReactor = "FGValleyShipReactor"
    case shipStowaway = "FGValleyShipStowaway"
    case shipPort = "FGValleyShipPort"
    case shipValve = "FGValleyShipValve"
    case shipGauge = "FGValleyShipGauge"
    case shipRocket = "FGValleyShipRocket"
    case shipHelmet = "FGValleyShipHelmet"
    case shipMoonRock = "FGValleyShipMoonRock"
    case shipFood = "FGValleyShipFood"
    case shipSatellite = "FGValleyShipSatellite"
    case shipCell = "FGValleyShipCell"
    case shipDisks = "FGValleyShipDisks"
    case shipSprout = "FGValleyShipSprout"
    case shipSpecimen = "FGValleyShipSpecimen"
    case seaFarDay = "FGValleySeaFarDay"
    case seaNearDay = "FGValleySeaNearDay"
    case seaRaysDay = "FGValleySeaRaysDay"
    case seaWhaleDay = "FGValleySeaWhaleDay"
    case seaRiseDay = "FGValleySeaRiseDay"
    case seaReefDay = "FGValleySeaReefDay"
    case seaEdgeDay = "FGValleySeaEdgeDay"
    case seaFarDusk = "FGValleySeaFarDusk"
    case seaNearDusk = "FGValleySeaNearDusk"
    case seaRaysDusk = "FGValleySeaRaysDusk"
    case seaWhaleDusk = "FGValleySeaWhaleDusk"
    case seaRiseDusk = "FGValleySeaRiseDusk"
    case seaReefDusk = "FGValleySeaReefDusk"
    case seaEdgeDusk = "FGValleySeaEdgeDusk"
    case seaFarNight = "FGValleySeaFarNight"
    case seaNearNight = "FGValleySeaNearNight"
    case seaRaysNight = "FGValleySeaRaysNight"
    case seaWhaleNight = "FGValleySeaWhaleNight"
    case seaRiseNight = "FGValleySeaRiseNight"
    case seaReefNight = "FGValleySeaReefNight"
    case seaEdgeNight = "FGValleySeaEdgeNight"
    case seaBedDay = "FGValleySeaBedDay"
    case seaBedDusk = "FGValleySeaBedDusk"
    case seaBedNight = "FGValleySeaBedNight"
    case seaWreckDay = "FGValleySeaWreckDay"
    case seaWreckDusk = "FGValleySeaWreckDusk"
    case seaWreckNight = "FGValleySeaWreckNight"
    case seaRocksDay = "FGValleySeaRocksDay"
    case seaRocksDusk = "FGValleySeaRocksDusk"
    case seaRocksNight = "FGValleySeaRocksNight"
    case seaFanDay = "FGValleySeaFanDay"
    case seaFanDusk = "FGValleySeaFanDusk"
    case seaFanNight = "FGValleySeaFanNight"
    case seaPipesDay = "FGValleySeaPipesDay"
    case seaPipesDusk = "FGValleySeaPipesDusk"
    case seaPipesNight = "FGValleySeaPipesNight"
    case seaBrainDay = "FGValleySeaBrainDay"
    case seaBrainDusk = "FGValleySeaBrainDusk"
    case seaBrainNight = "FGValleySeaBrainNight"
    case seaWeeds1Day = "FGValleySeaWeeds1Day"
    case seaWeeds1Dusk = "FGValleySeaWeeds1Dusk"
    case seaWeeds1Night = "FGValleySeaWeeds1Night"
    case seaWeeds2Day = "FGValleySeaWeeds2Day"
    case seaWeeds2Dusk = "FGValleySeaWeeds2Dusk"
    case seaWeeds2Night = "FGValleySeaWeeds2Night"
    case seaWeeds3Day = "FGValleySeaWeeds3Day"
    case seaWeeds3Dusk = "FGValleySeaWeeds3Dusk"
    case seaWeeds3Night = "FGValleySeaWeeds3Night"
    case seaWeeds4Day = "FGValleySeaWeeds4Day"
    case seaWeeds4Dusk = "FGValleySeaWeeds4Dusk"
    case seaWeeds4Night = "FGValleySeaWeeds4Night"
    case seaAmphora = "FGValleySeaAmphora"
    case seaCoffer = "FGValleySeaCoffer"
    case seaCofferNight = "FGValleySeaCofferNight"
    case seaPodiumSmall = "FGValleySeaPodiumSmall"
    case seaPodiumSmallNight = "FGValleySeaPodiumSmallNight"
    case seaPodiumMedium = "FGValleySeaPodiumMedium"
    case seaPodiumMediumNight = "FGValleySeaPodiumMediumNight"
    case seaPodiumLarge = "FGValleySeaPodiumLarge"
    case seaPodiumLargeNight = "FGValleySeaPodiumLargeNight"
    case seaShelf = "FGValleySeaShelf"
    case seaShelfNight = "FGValleySeaShelfNight"
    case seaJelly1 = "FGValleySeaJelly1"
    case seaAir1 = "FGValleySeaAir1"
    case seaClam1 = "FGValleySeaClam1"
    case seaJelly2 = "FGValleySeaJelly2"
    case seaAir2 = "FGValleySeaAir2"
    case seaClam2 = "FGValleySeaClam2"
    case seaJelly3 = "FGValleySeaJelly3"
    case seaAir3 = "FGValleySeaAir3"
    case seaClam3 = "FGValleySeaClam3"
    case seaShoal1 = "FGValleySeaShoal1"
    case seaShoal2 = "FGValleySeaShoal2"
    case seaShade = "FGValleySeaShade"
    case seaBoard = "FGValleySeaBoard"
    case seaCounter = "FGValleySeaCounter"
    case seaAwning = "FGValleySeaAwning"
    case seaStand = "FGValleySeaStand"
    case seaSide = "FGValleySeaSide"
    case seaLamp = "FGValleySeaLamp"
    case seaOctopus = "FGValleySeaOctopus"
    case seaHorse = "FGValleySeaHorse"
    case seaPuffer = "FGValleySeaPuffer"
    case seaDiver = "FGValleySeaDiver"
    case seaSubmarine = "FGValleySeaSubmarine"
    case seaGoblet = "FGValleySeaGoblet"
    case seaPlate = "FGValleySeaPlate"
    case seaWheel = "FGValleySeaWheel"
    case gardenFarDay = "FGValleyGardenFarDay"
    case gardenStonesDay = "FGValleyGardenStonesDay"
    case gardenEdgeDay = "FGValleyGardenEdgeDay"
    case gardenFarDusk = "FGValleyGardenFarDusk"
    case gardenStonesDusk = "FGValleyGardenStonesDusk"
    case gardenEdgeDusk = "FGValleyGardenEdgeDusk"
    case gardenFarNight = "FGValleyGardenFarNight"
    case gardenStonesNight = "FGValleyGardenStonesNight"
    case gardenEdgeNight = "FGValleyGardenEdgeNight"
    case gardenPagodaDay = "FGValleyGardenPagodaDay"
    case gardenPagodaDusk = "FGValleyGardenPagodaDusk"
    case gardenPagodaNight = "FGValleyGardenPagodaNight"
    case gardenCherryDay = "FGValleyGardenCherryDay"
    case gardenCherryDusk = "FGValleyGardenCherryDusk"
    case gardenCherryNight = "FGValleyGardenCherryNight"
    case gardenFenceDay = "FGValleyGardenFenceDay"
    case gardenFenceDusk = "FGValleyGardenFenceDusk"
    case gardenFenceNight = "FGValleyGardenFenceNight"
    case gardenHedgeDay = "FGValleyGardenHedgeDay"
    case gardenHedgeDusk = "FGValleyGardenHedgeDusk"
    case gardenHedgeNight = "FGValleyGardenHedgeNight"
    case gardenPatioDay = "FGValleyGardenPatioDay"
    case gardenPatioDusk = "FGValleyGardenPatioDusk"
    case gardenPatioNight = "FGValleyGardenPatioNight"
    case gardenLanternDay = "FGValleyGardenLanternDay"
    case gardenLanternDusk = "FGValleyGardenLanternDusk"
    case gardenLanternNight = "FGValleyGardenLanternNight"
    case gardenBridgeDay = "FGValleyGardenBridgeDay"
    case gardenBridgeDusk = "FGValleyGardenBridgeDusk"
    case gardenBridgeNight = "FGValleyGardenBridgeNight"
    case gardenBonsaiDay = "FGValleyGardenBonsaiDay"
    case gardenBonsaiDusk = "FGValleyGardenBonsaiDusk"
    case gardenBonsaiNight = "FGValleyGardenBonsaiNight"
    case gardenBouldersDay = "FGValleyGardenBouldersDay"
    case gardenBouldersDusk = "FGValleyGardenBouldersDusk"
    case gardenBouldersNight = "FGValleyGardenBouldersNight"
    case gardenSpout1Day = "FGValleyGardenSpout1Day"
    case gardenSpout1Dusk = "FGValleyGardenSpout1Dusk"
    case gardenSpout1Night = "FGValleyGardenSpout1Night"
    case gardenSpout2Day = "FGValleyGardenSpout2Day"
    case gardenSpout2Dusk = "FGValleyGardenSpout2Dusk"
    case gardenSpout2Night = "FGValleyGardenSpout2Night"
    case gardenSpout3Day = "FGValleyGardenSpout3Day"
    case gardenSpout3Dusk = "FGValleyGardenSpout3Dusk"
    case gardenSpout3Night = "FGValleyGardenSpout3Night"
    case gardenStepSmall = "FGValleyGardenStepSmall"
    case gardenStepSmallNight = "FGValleyGardenStepSmallNight"
    case gardenStepMedium = "FGValleyGardenStepMedium"
    case gardenStepMediumNight = "FGValleyGardenStepMediumNight"
    case gardenStepLarge = "FGValleyGardenStepLarge"
    case gardenStepLargeNight = "FGValleyGardenStepLargeNight"
    case gardenShelf = "FGValleyGardenShelf"
    case gardenShelfNight = "FGValleyGardenShelfNight"
    case gardenPetals1 = "FGValleyGardenPetals1"
    case gardenPetals2 = "FGValleyGardenPetals2"
    case gardenPetals3 = "FGValleyGardenPetals3"
    case gardenPetals4 = "FGValleyGardenPetals4"
    case gardenPetals5 = "FGValleyGardenPetals5"
    case gardenPetals6 = "FGValleyGardenPetals6"
    case gardenBird1 = "FGValleyGardenBird1"
    case gardenBird2 = "FGValleyGardenBird2"
    case gardenBird3 = "FGValleyGardenBird3"
    case gardenShade = "FGValleyGardenShade"
    case gardenBoard = "FGValleyGardenBoard"
    case gardenCounter = "FGValleyGardenCounter"
    case gardenAwning = "FGValleyGardenAwning"
    case gardenStand = "FGValleyGardenStand"
    case gardenSide = "FGValleyGardenSide"
    case gardenLamp = "FGValleyGardenLamp"
    case gardenSpring = "FGValleyGardenSpring"
    case gardenChime = "FGValleyGardenChime"
    case gardenFan = "FGValleyGardenFan"
    case gardenWisher = "FGValleyGardenWisher"
    case gardenTeapot = "FGValleyGardenTeapot"
    case gardenCrane = "FGValleyGardenCrane"
    case gardenDango = "FGValleyGardenDango"
    case gardenDoll = "FGValleyGardenDoll"
    case gardenUmbrella = "FGValleyGardenUmbrella"
    case gardenDrum = "FGValleyGardenDrum"
    case gardenMask = "FGValleyGardenMask"
    case gardenKoi = "FGValleyGardenKoi"
    case gardenBento = "FGValleyGardenBento"
    case keepWindowDay = "FGValleyKeepWindowDay"
    case keepUnderDay = "FGValleyKeepUnderDay"
    case keepEdgeDay = "FGValleyKeepEdgeDay"
    case keepWindowDusk = "FGValleyKeepWindowDusk"
    case keepUnderDusk = "FGValleyKeepUnderDusk"
    case keepEdgeDusk = "FGValleyKeepEdgeDusk"
    case keepWindowNight = "FGValleyKeepWindowNight"
    case keepUnderNight = "FGValleyKeepUnderNight"
    case keepEdgeNight = "FGValleyKeepEdgeNight"
    case keepWallDay = "FGValleyKeepWallDay"
    case keepWallDusk = "FGValleyKeepWallDusk"
    case keepWallNight = "FGValleyKeepWallNight"
    case keepPlinthDay = "FGValleyKeepPlinthDay"
    case keepPlinthDusk = "FGValleyKeepPlinthDusk"
    case keepPlinthNight = "FGValleyKeepPlinthNight"
    case keepFlagsDay = "FGValleyKeepFlagsDay"
    case keepFlagsDusk = "FGValleyKeepFlagsDusk"
    case keepFlagsNight = "FGValleyKeepFlagsNight"
    case keepPillarDay = "FGValleyKeepPillarDay"
    case keepPillarDusk = "FGValleyKeepPillarDusk"
    case keepPillarNight = "FGValleyKeepPillarNight"
    case keepPillarFootDay = "FGValleyKeepPillarFootDay"
    case keepPillarFootDusk = "FGValleyKeepPillarFootDusk"
    case keepPillarFootNight = "FGValleyKeepPillarFootNight"
    case keepBannerRedDay = "FGValleyKeepBannerRedDay"
    case keepBannerRedDusk = "FGValleyKeepBannerRedDusk"
    case keepBannerRedNight = "FGValleyKeepBannerRedNight"
    case keepBannerBlueDay = "FGValleyKeepBannerBlueDay"
    case keepBannerBlueDusk = "FGValleyKeepBannerBlueDusk"
    case keepBannerBlueNight = "FGValleyKeepBannerBlueNight"
    case keepBracket = "FGValleyKeepBracket"
    case keepBracketNight = "FGValleyKeepBracketNight"
    case keepArmour = "FGValleyKeepArmour"
    case keepArmourNight = "FGValleyKeepArmourNight"
    case keepCell = "FGValleyKeepCell"
    case keepCellNight = "FGValleyKeepCellNight"
    case keepCoffer = "FGValleyKeepCoffer"
    case keepCofferNight = "FGValleyKeepCofferNight"
    case keepCofferOpen = "FGValleyKeepCofferOpen"
    case keepCofferOpenNight = "FGValleyKeepCofferOpenNight"
    case keepBarrels = "FGValleyKeepBarrels"
    case keepBarrelsNight = "FGValleyKeepBarrelsNight"
    case keepCandles = "FGValleyKeepCandles"
    case keepCandlesNight = "FGValleyKeepCandlesNight"
    case keepDaisSmall = "FGValleyKeepDaisSmall"
    case keepDaisSmallNight = "FGValleyKeepDaisSmallNight"
    case keepDaisMedium = "FGValleyKeepDaisMedium"
    case keepDaisMediumNight = "FGValleyKeepDaisMediumNight"
    case keepDaisLarge = "FGValleyKeepDaisLarge"
    case keepDaisLargeNight = "FGValleyKeepDaisLargeNight"
    case keepShelf = "FGValleyKeepShelf"
    case keepShelfNight = "FGValleyKeepShelfNight"
    case keepFire1 = "FGValleyKeepFire1"
    case keepFire2 = "FGValleyKeepFire2"
    case keepFire3 = "FGValleyKeepFire3"
    case keepFire4 = "FGValleyKeepFire4"
    case keepStare1 = "FGValleyKeepStare1"
    case keepBat1 = "FGValleyKeepBat1"
    case keepStare2 = "FGValleyKeepStare2"
    case keepBat2 = "FGValleyKeepBat2"
    case keepShade = "FGValleyKeepShade"
    case keepBoard = "FGValleyKeepBoard"
    case keepCounter = "FGValleyKeepCounter"
    case keepAwning = "FGValleyKeepAwning"
    case keepAltar = "FGValleyKeepAltar"
    case keepSide = "FGValleyKeepSide"
    case keepLamp = "FGValleyKeepLamp"
    case keepBoss = "FGValleyKeepBoss"
    case keepPotionRed = "FGValleyKeepPotionRed"
    case keepPotionBlue = "FGValleyKeepPotionBlue"
    case keepPotionGreen = "FGValleyKeepPotionGreen"
    case keepCrown = "FGValleyKeepCrown"
    case keepTome = "FGValleyKeepTome"
    case keepSkull = "FGValleyKeepSkull"
    case keepSword = "FGValleyKeepSword"
    case keepShield = "FGValleyKeepShield"
    case keepSwords = "FGValleyKeepSwords"
    case keepEgg = "FGValleyKeepEgg"
    case keepScroll = "FGValleyKeepScroll"
    case keepOrb = "FGValleyKeepOrb"
    case keepDie = "FGValleyKeepDie"
    case keepKeys = "FGValleyKeepKeys"
    case keepHam = "FGValleyKeepHam"
    case workWindowDay = "FGValleyWorkWindowDay"
    case workUnderDay = "FGValleyWorkUnderDay"
    case workEdgeDay = "FGValleyWorkEdgeDay"
    case workWindowDusk = "FGValleyWorkWindowDusk"
    case workUnderDusk = "FGValleyWorkUnderDusk"
    case workEdgeDusk = "FGValleyWorkEdgeDusk"
    case workWindowNight = "FGValleyWorkWindowNight"
    case workUnderNight = "FGValleyWorkUnderNight"
    case workEdgeNight = "FGValleyWorkEdgeNight"
    case workWallDay = "FGValleyWorkWallDay"
    case workWallDusk = "FGValleyWorkWallDusk"
    case workWallNight = "FGValleyWorkWallNight"
    case workFootDay = "FGValleyWorkFootDay"
    case workFootDusk = "FGValleyWorkFootDusk"
    case workFootNight = "FGValleyWorkFootNight"
    case workFloorDay = "FGValleyWorkFloorDay"
    case workFloorDusk = "FGValleyWorkFloorDusk"
    case workFloorNight = "FGValleyWorkFloorNight"
    case workGarland = "FGValleyWorkGarland"
    case workGarlandNight = "FGValleyWorkGarlandNight"
    case workTree = "FGValleyWorkTree"
    case workTreeNight = "FGValleyWorkTreeNight"
    case workTreeSmall = "FGValleyWorkTreeSmall"
    case workTreeSmallNight = "FGValleyWorkTreeSmallNight"
    case workCane = "FGValleyWorkCane"
    case workCaneNight = "FGValleyWorkCaneNight"
    case workCaneFoot = "FGValleyWorkCaneFoot"
    case workCaneFootNight = "FGValleyWorkCaneFootNight"
    case workBelt = "FGValleyWorkBelt"
    case workBeltNight = "FGValleyWorkBeltNight"
    case workTunnel = "FGValleyWorkTunnel"
    case workTunnelNight = "FGValleyWorkTunnelNight"
    case workMachine = "FGValleyWorkMachine"
    case workMachineNight = "FGValleyWorkMachineNight"
    case workSoldier = "FGValleyWorkSoldier"
    case workSoldierNight = "FGValleyWorkSoldierNight"
    case workHorse = "FGValleyWorkHorse"
    case workHorseNight = "FGValleyWorkHorseNight"
    case workSack = "FGValleyWorkSack"
    case workSackNight = "FGValleyWorkSackNight"
    case workBench = "FGValleyWorkBench"
    case workBenchNight = "FGValleyWorkBenchNight"
    case workPegs = "FGValleyWorkPegs"
    case workPegsNight = "FGValleyWorkPegsNight"
    case workCalendar = "FGValleyWorkCalendar"
    case workCalendarNight = "FGValleyWorkCalendarNight"
    case workWreath = "FGValleyWorkWreath"
    case workWreathNight = "FGValleyWorkWreathNight"
    case workSleighSmall = "FGValleyWorkSleighSmall"
    case workSleighSmallNight = "FGValleyWorkSleighSmallNight"
    case workSleighMedium = "FGValleyWorkSleighMedium"
    case workSleighMediumNight = "FGValleyWorkSleighMediumNight"
    case workSleighLarge = "FGValleyWorkSleighLarge"
    case workSleighLargeNight = "FGValleyWorkSleighLargeNight"
    case workShelf = "FGValleyWorkShelf"
    case workShelfNight = "FGValleyWorkShelfNight"
    case workLights1 = "FGValleyWorkLights1"
    case workLightsSmall1 = "FGValleyWorkLightsSmall1"
    case workLights2 = "FGValleyWorkLights2"
    case workLightsSmall2 = "FGValleyWorkLightsSmall2"
    case workParade = "FGValleyWorkParade"
    case workReindeer = "FGValleyWorkReindeer"
    case workShade = "FGValleyWorkShade"
    case workBoard = "FGValleyWorkBoard"
    case workCounter = "FGValleyWorkCounter"
    case workAwning = "FGValleyWorkAwning"
    case workPresent = "FGValleyWorkPresent"
    case workSide = "FGValleyWorkSide"
    case workLamp = "FGValleyWorkLamp"
    case workGingerbread = "FGValleyWorkGingerbread"
    case workTeddy = "FGValleyWorkTeddy"
    case workDrum = "FGValleyWorkDrum"
    case workEngine = "FGValleyWorkEngine"
    case workCookies = "FGValleyWorkCookies"
    case workBauble = "FGValleyWorkBauble"
    case workBaubleBlue = "FGValleyWorkBaubleBlue"
    case workBell = "FGValleyWorkBell"
    case workStocking = "FGValleyWorkStocking"
    case workPoinsettia = "FGValleyWorkPoinsettia"
    case workSweets = "FGValleyWorkSweets"
    case workLetter = "FGValleyWorkLetter"
    case workGiftRed = "FGValleyWorkGiftRed"
    case workGiftBlue = "FGValleyWorkGiftBlue"
    case workGiftGreen = "FGValleyWorkGiftGreen"
    case towerFaceDay = "FGValleyTowerFaceDay"
    case towerFaceLargeDay = "FGValleyTowerFaceLargeDay"
    case towerUnderDay = "FGValleyTowerUnderDay"
    case towerEdgeDay = "FGValleyTowerEdgeDay"
    case towerFaceDusk = "FGValleyTowerFaceDusk"
    case towerFaceLargeDusk = "FGValleyTowerFaceLargeDusk"
    case towerUnderDusk = "FGValleyTowerUnderDusk"
    case towerEdgeDusk = "FGValleyTowerEdgeDusk"
    case towerFaceNight = "FGValleyTowerFaceNight"
    case towerFaceLargeNight = "FGValleyTowerFaceLargeNight"
    case towerUnderNight = "FGValleyTowerUnderNight"
    case towerEdgeNight = "FGValleyTowerEdgeNight"
    case towerWallDay = "FGValleyTowerWallDay"
    case towerWallDusk = "FGValleyTowerWallDusk"
    case towerWallNight = "FGValleyTowerWallNight"
    case towerFootDay = "FGValleyTowerFootDay"
    case towerFootDusk = "FGValleyTowerFootDusk"
    case towerFootNight = "FGValleyTowerFootNight"
    case towerFloorDay = "FGValleyTowerFloorDay"
    case towerFloorDusk = "FGValleyTowerFloorDusk"
    case towerFloorNight = "FGValleyTowerFloorNight"
    case towerMirror = "FGValleyTowerMirror"
    case towerMirrorNight = "FGValleyTowerMirrorNight"
    case towerBalloons = "FGValleyTowerBalloons"
    case towerBalloonsNight = "FGValleyTowerBalloonsNight"
    case towerTable = "FGValleyTowerTable"
    case towerTableNight = "FGValleyTowerTableNight"
    case towerGramophone = "FGValleyTowerGramophone"
    case towerGramophoneNight = "FGValleyTowerGramophoneNight"
    case towerBell = "FGValleyTowerBell"
    case towerBellNight = "FGValleyTowerBellNight"
    case towerStageSmall = "FGValleyTowerStageSmall"
    case towerStageSmallNight = "FGValleyTowerStageSmallNight"
    case towerStageMedium = "FGValleyTowerStageMedium"
    case towerStageMediumNight = "FGValleyTowerStageMediumNight"
    case towerStageLarge = "FGValleyTowerStageLarge"
    case towerStageLargeNight = "FGValleyTowerStageLargeNight"
    case towerShelf = "FGValleyTowerShelf"
    case towerShelfNight = "FGValleyTowerShelfNight"
    case towerWheel1 = "FGValleyTowerWheel1"
    case towerWheel2 = "FGValleyTowerWheel2"
    case towerWheel3 = "FGValleyTowerWheel3"
    case towerWheel4 = "FGValleyTowerWheel4"
    case towerBigWheel1 = "FGValleyTowerBigWheel1"
    case towerBigWheel2 = "FGValleyTowerBigWheel2"
    case towerBigWheel3 = "FGValleyTowerBigWheel3"
    case towerBigWheel4 = "FGValleyTowerBigWheel4"
    case towerBigWheel5 = "FGValleyTowerBigWheel5"
    case towerBigWheel6 = "FGValleyTowerBigWheel6"
    case towerPendulum1 = "FGValleyTowerPendulum1"
    case towerFireGold1 = "FGValleyTowerFireGold1"
    case towerFireRose1 = "FGValleyTowerFireRose1"
    case towerFireMint1 = "FGValleyTowerFireMint1"
    case towerPendulum2 = "FGValleyTowerPendulum2"
    case towerFireGold2 = "FGValleyTowerFireGold2"
    case towerFireRose2 = "FGValleyTowerFireRose2"
    case towerFireMint2 = "FGValleyTowerFireMint2"
    case towerPendulum3 = "FGValleyTowerPendulum3"
    case towerFireGold3 = "FGValleyTowerFireGold3"
    case towerFireRose3 = "FGValleyTowerFireRose3"
    case towerFireMint3 = "FGValleyTowerFireMint3"
    case towerPendulum4 = "FGValleyTowerPendulum4"
    case towerFireGold4 = "FGValleyTowerFireGold4"
    case towerFireRose4 = "FGValleyTowerFireRose4"
    case towerFireMint4 = "FGValleyTowerFireMint4"
    case towerPendulum5 = "FGValleyTowerPendulum5"
    case towerFireGold5 = "FGValleyTowerFireGold5"
    case towerFireRose5 = "FGValleyTowerFireRose5"
    case towerFireMint5 = "FGValleyTowerFireMint5"
    case towerShine1 = "FGValleyTowerShine1"
    case towerShine2 = "FGValleyTowerShine2"
    case towerShine3 = "FGValleyTowerShine3"
    case towerShade = "FGValleyTowerShade"
    case towerCuckoo = "FGValleyTowerCuckoo"
    case towerLamp = "FGValleyTowerLamp"
    case towerSide = "FGValleyTowerSide"
    case towerBoard = "FGValleyTowerBoard"
    case towerCounter = "FGValleyTowerCounter"
    case towerAwning = "FGValleyTowerAwning"
    case towerBox = "FGValleyTowerBox"
    case towerGrapes = "FGValleyTowerGrapes"
    case towerHatCoral = "FGValleyTowerHatCoral"
    case towerHatBlue = "FGValleyTowerHatBlue"
    case towerBlower = "FGValleyTowerBlower"
    case towerMask = "FGValleyTowerMask"
    case towerHourglass = "FGValleyTowerHourglass"
    case towerAlarm = "FGValleyTowerAlarm"
    case towerPocket = "FGValleyTowerPocket"
    case towerBall = "FGValleyTowerBall"
    case towerFirstDay = "FGValleyTowerFirstDay"
    case towerRattle = "FGValleyTowerRattle"
    case towerCog = "FGValleyTowerCog"
    case towerSparklers = "FGValleyTowerSparklers"
    case towerTopHat = "FGValleyTowerTopHat"
    case loveUnderDay = "FGValleyLoveUnderDay"
    case loveEdgeDay = "FGValleyLoveEdgeDay"
    case loveUnderDusk = "FGValleyLoveUnderDusk"
    case loveEdgeDusk = "FGValleyLoveEdgeDusk"
    case loveUnderNight = "FGValleyLoveUnderNight"
    case loveEdgeNight = "FGValleyLoveEdgeNight"
    case loveHedgeDay = "FGValleyLoveHedgeDay"
    case loveHedgeDusk = "FGValleyLoveHedgeDusk"
    case loveHedgeNight = "FGValleyLoveHedgeNight"
    case loveHedgeTopDay = "FGValleyLoveHedgeTopDay"
    case loveHedgeTopDusk = "FGValleyLoveHedgeTopDusk"
    case loveHedgeTopNight = "FGValleyLoveHedgeTopNight"
    case loveWaterDay = "FGValleyLoveWaterDay"
    case loveWaterDusk = "FGValleyLoveWaterDusk"
    case loveWaterNight = "FGValleyLoveWaterNight"
    case lovePierDay = "FGValleyLovePierDay"
    case lovePierDusk = "FGValleyLovePierDusk"
    case lovePierNight = "FGValleyLovePierNight"
    case loveFarDay = "FGValleyLoveFarDay"
    case loveFarDusk = "FGValleyLoveFarDusk"
    case loveFarNight = "FGValleyLoveFarNight"
    case loveTunnel = "FGValleyLoveTunnel"
    case loveTunnelNight = "FGValleyLoveTunnelNight"
    case loveTunnelLarge = "FGValleyLoveTunnelLarge"
    case loveTunnelLargeNight = "FGValleyLoveTunnelLargeNight"
    case loveSwan = "FGValleyLoveSwan"
    case loveSwanNight = "FGValleyLoveSwanNight"
    case loveBalloon = "FGValleyLoveBalloon"
    case loveBalloonNight = "FGValleyLoveBalloonNight"
    case lovePost = "FGValleyLovePost"
    case lovePostNight = "FGValleyLovePostNight"
    case loveBench = "FGValleyLoveBench"
    case loveBenchNight = "FGValleyLoveBenchNight"
    case loveBarrow = "FGValleyLoveBarrow"
    case loveBarrowNight = "FGValleyLoveBarrowNight"
    case loveMailbox = "FGValleyLoveMailbox"
    case loveMailboxNight = "FGValleyLoveMailboxNight"
    case loveStageSmall = "FGValleyLoveStageSmall"
    case loveStageSmallNight = "FGValleyLoveStageSmallNight"
    case loveStageMedium = "FGValleyLoveStageMedium"
    case loveStageMediumNight = "FGValleyLoveStageMediumNight"
    case loveStageLarge = "FGValleyLoveStageLarge"
    case loveStageLargeNight = "FGValleyLoveStageLargeNight"
    case loveShelf = "FGValleyLoveShelf"
    case loveShelfNight = "FGValleyLoveShelfNight"
    case loveBulbs1 = "FGValleyLoveBulbs1"
    case loveBulbsLarge1 = "FGValleyLoveBulbsLarge1"
    case loveBulbs2 = "FGValleyLoveBulbs2"
    case loveBulbsLarge2 = "FGValleyLoveBulbsLarge2"
    case loveHearts1 = "FGValleyLoveHearts1"
    case loveHearts2 = "FGValleyLoveHearts2"
    case loveHearts3 = "FGValleyLoveHearts3"
    case loveHearts4 = "FGValleyLoveHearts4"
    case loveHearts5 = "FGValleyLoveHearts5"
    case loveShade = "FGValleyLoveShade"
    case loveCats = "FGValleyLoveCats"
    case loveLamp = "FGValleyLoveLamp"
    case loveGarland = "FGValleyLoveGarland"
    case loveSide = "FGValleyLoveSide"
    case loveBoard = "FGValleyLoveBoard"
    case loveCounter = "FGValleyLoveCounter"
    case loveAwning = "FGValleyLoveAwning"
    case loveBox = "FGValleyLoveBox"
    case loveBonbons = "FGValleyLoveBonbons"
    case loveVase = "FGValleyLoveVase"
    case loveLetter = "FGValleyLoveLetter"
    case loveLolly = "FGValleyLoveLolly"
    case loveCupcake = "FGValleyLoveCupcake"
    case loveKite = "FGValleyLoveKite"
    case loveMixtape = "FGValleyLoveMixtape"
    case lovePerfume = "FGValleyLovePerfume"
    case loveRing = "FGValleyLoveRing"
    case loveBow = "FGValleyLoveBow"
    case loveMugs = "FGValleyLoveMugs"
    case lovePhotos = "FGValleyLovePhotos"
    case lovePadlock = "FGValleyLovePadlock"
    case loveBerry = "FGValleyLoveBerry"
    case spookUnderDay = "FGValleySpookUnderDay"
    case spookEdgeDay = "FGValleySpookEdgeDay"
    case spookUnderDusk = "FGValleySpookUnderDusk"
    case spookEdgeDusk = "FGValleySpookEdgeDusk"
    case spookUnderNight = "FGValleySpookUnderNight"
    case spookEdgeNight = "FGValleySpookEdgeNight"
    case spookFieldDay = "FGValleySpookFieldDay"
    case spookFieldDusk = "FGValleySpookFieldDusk"
    case spookFieldNight = "FGValleySpookFieldNight"
    case spookFenceDay = "FGValleySpookFenceDay"
    case spookFenceDusk = "FGValleySpookFenceDusk"
    case spookFenceNight = "FGValleySpookFenceNight"
    case spookHouseDay = "FGValleySpookHouseDay"
    case spookHouseDusk = "FGValleySpookHouseDusk"
    case spookHouseNight = "FGValleySpookHouseNight"
    case spookHillsDay = "FGValleySpookHillsDay"
    case spookHillsDusk = "FGValleySpookHillsDusk"
    case spookHillsNight = "FGValleySpookHillsNight"
    case spookTree = "FGValleySpookTree"
    case spookTreeNight = "FGValleySpookTreeNight"
    case spookHeap = "FGValleySpookHeap"
    case spookHeapNight = "FGValleySpookHeapNight"
    case spookScarecrow = "FGValleySpookScarecrow"
    case spookScarecrowNight = "FGValleySpookScarecrowNight"
    case spookCauldron = "FGValleySpookCauldron"
    case spookCauldronNight = "FGValleySpookCauldronNight"
    case spookStones = "FGValleySpookStones"
    case spookStonesNight = "FGValleySpookStonesNight"
    case spookLantern = "FGValleySpookLantern"
    case spookLanternNight = "FGValleySpookLanternNight"
    case spookBalesSmall = "FGValleySpookBalesSmall"
    case spookBalesSmallNight = "FGValleySpookBalesSmallNight"
    case spookBalesMedium = "FGValleySpookBalesMedium"
    case spookBalesMediumNight = "FGValleySpookBalesMediumNight"
    case spookBalesLarge = "FGValleySpookBalesLarge"
    case spookBalesLargeNight = "FGValleySpookBalesLargeNight"
    case spookShelf = "FGValleySpookShelf"
    case spookShelfNight = "FGValleySpookShelfNight"
    case spookMoon = "FGValleySpookMoon"
    case spookGhost1 = "FGValleySpookGhost1"
    case spookGhost2 = "FGValleySpookGhost2"
    case spookGhost3 = "FGValleySpookGhost3"
    case spookGhost4 = "FGValleySpookGhost4"
    case spookBat1 = "FGValleySpookBat1"
    case spookBat2 = "FGValleySpookBat2"
    case spookHeapGlint = "FGValleySpookHeapGlint"
    case spookLanternGlint = "FGValleySpookLanternGlint"
    case spookShade = "FGValleySpookShade"
    case spookDen = "FGValleySpookDen"
    case spookLamp = "FGValleySpookLamp"
    case spookWeb = "FGValleySpookWeb"
    case spookGarland = "FGValleySpookGarland"
    case spookSide = "FGValleySpookSide"
    case spookBoard = "FGValleySpookBoard"
    case spookCounter = "FGValleySpookCounter"
    case spookAwning = "FGValleySpookAwning"
    case spookCrate = "FGValleySpookCrate"
    case spookCandies = "FGValleySpookCandies"
    case spookWitchHat = "FGValleySpookWitchHat"
    case spookBroom = "FGValleySpookBroom"
    case spookCandles = "FGValleySpookCandles"
    case spookSpider = "FGValleySpookSpider"
    case spookPotion = "FGValleySpookPotion"
    case spookPotionPink = "FGValleySpookPotionPink"
    case spookSkull = "FGValleySpookSkull"
    case spookCat = "FGValleySpookCat"
    case spookLolly = "FGValleySpookLolly"
    case spookBook = "FGValleySpookBook"
    case spookOwl = "FGValleySpookOwl"
    case spookJack = "FGValleySpookJack"
    case grottoWall = "FGValleyGrottoWall"
    case grottoChamber = "FGValleyGrottoChamber"
    case grottoRoofFar = "FGValleyGrottoRoofFar"
    case grottoRoof = "FGValleyGrottoRoof"
    case grottoLake = "FGValleyGrottoLake"
    case grottoGiants = "FGValleyGrottoGiants"
    case grottoCluster = "FGValleyGrottoCluster"
    case grottoSprig = "FGValleyGrottoSprig"
    case grottoShore = "FGValleyGrottoShore"
    case royalMoon = "FGValleyRoyalMoon"
    case royalCastle = "FGValleyRoyalCastle"
    case royalPeaks = "FGValleyRoyalPeaks"
    case royalLake = "FGValleyRoyalLake"
    case royalPines = "FGValleyRoyalPines"
    case royalTerrace = "FGValleyRoyalTerrace"
    case royalLamp = "FGValleyRoyalLamp"
    case royalFountain = "FGValleyRoyalFountain"
    case lavaPeaks = "FGValleyLavaPeaks"
    case lavaVolcano = "FGValleyLavaVolcano"
    case lavaSmoke = "FGValleyLavaSmoke"
    case lavaFort = "FGValleyLavaFort"
    case lavaRiver = "FGValleyLavaRiver"
    case lavaBasalt = "FGValleyLavaBasalt"
    case ruinWoodFar = "FGValleyRuinWoodFar"
    case ruinWood = "FGValleyRuinWood"
    case ruinCanopy = "FGValleyRuinCanopy"
    case ruinGate = "FGValleyRuinGate"
    case ruinPillar = "FGValleyRuinPillar"
    case ruinFloor = "FGValleyRuinFloor"
    case ruinTree = "FGValleyRuinTree"
    case isleBig = "FGValleyIsleBig"
    case isleMedium = "FGValleyIsleMedium"
    case isleSmall = "FGValleyIsleSmall"
    case isleBridge = "FGValleyIsleBridge"
    case isleCloudsFar = "FGValleyIsleCloudsFar"
    case isleClouds = "FGValleyIsleClouds"
    case shroomHouse = "FGValleyShroomHouse"
    case shroomCottage = "FGValleyShroomCottage"
    case shroomHut = "FGValleyShroomHut"
    case shroomHills = "FGValleyShroomHills"
    case shroomLawn = "FGValleyShroomLawn"
    case shroomPath = "FGValleyShroomPath"
    case shroomLamp = "FGValleyShroomLamp"
    case shroomGarland = "FGValleyShroomGarland"
    case polarAurora = "FGValleyPolarAurora"
    case polarPeaks = "FGValleyPolarPeaks"
    case polarLake = "FGValleyPolarLake"
    case polarPine = "FGValleyPolarPine"
    case polarPineSmall = "FGValleyPolarPineSmall"
    case polarIgloo = "FGValleyPolarIgloo"
    case polarPenguins = "FGValleyPolarPenguins"
    case polarSnow = "FGValleyPolarSnow"
    case duneSun = "FGValleyDuneSun"
    case dunePyramids = "FGValleyDunePyramids"
    case duneTemple = "FGValleyDuneTemple"
    case duneSand = "FGValleyDuneSand"
    case duneOasis = "FGValleyDuneOasis"
    case duneCat = "FGValleyDuneCat"
    case shrineTemple = "FGValleyShrineTemple"
    case shrineIsle = "FGValleyShrineIsle"
    case shrineIsleSmall = "FGValleyShrineIsleSmall"
    case shrineBeam = "FGValleyShrineBeam"
    case shrineCloudsFar = "FGValleyShrineCloudsFar"
    case shrineClouds = "FGValleyShrineClouds"
    case sunkenCity = "FGValleySunkenCity"
    case sunkenFar = "FGValleySunkenFar"
    case sunkenRays = "FGValleySunkenRays"
    case sunkenFloor = "FGValleySunkenFloor"
    case sunkenColumn = "FGValleySunkenColumn"
    case balloonNote = "FGValleyBalloonNote"
    case balloonHeart = "FGValleyBalloonHeart"
    case balloonAlert = "FGValleyBalloonAlert"
    case balloonAsk = "FGValleyBalloonAsk"
    case balloonSleep = "FGValleyBalloonSleep"
    case balloonDots = "FGValleyBalloonDots"
    case balloonStar = "FGValleyBalloonStar"
    case deck = "FGValleyDeck"
    case deckOn = "FGValleyDeckOn"
    case deckPress = "FGValleyDeckPress"
    case spark = "FGValleySpark"
    case sparkWide = "FGValleySparkWide"
    case sparkOut = "FGValleySparkOut"
    case snow1 = "FGValleySnow1"
    case snow2 = "FGValleySnow2"
    case snow3 = "FGValleySnow3"
    case snow4 = "FGValleySnow4"
    case tear1 = "FGValleyTear1"
    case tear2 = "FGValleyTear2"
    case tear3 = "FGValleyTear3"
    case outfitClassic = "FGValleyOutfitClassic"
    case outfitBedroom = "FGValleyOutfitBedroom"
    case outfitArcade = "FGValleyOutfitArcade"
    case outfitBeach = "FGValleyOutfitBeach"
    case outfitCabin = "FGValleyOutfitCabin"
    case outfitCamp = "FGValleyOutfitCamp"
    case outfitRooftop = "FGValleyOutfitRooftop"
    case outfitSpaceship = "FGValleyOutfitSpaceship"
    case outfitSeabed = "FGValleyOutfitSeabed"
    case outfitGarden = "FGValleyOutfitGarden"
    case outfitCastle = "FGValleyOutfitCastle"
    case outfitChristmas = "FGValleyOutfitChristmas"
    case outfitNewYear = "FGValleyOutfitNewYear"
    case outfitValentine = "FGValleyOutfitValentine"
    case outfitHalloween = "FGValleyOutfitHalloween"
    case iconSearch = "FGValleyIconSearch"
    case iconPlus = "FGValleyIconPlus"
    case iconGear = "FGValleyIconGear"
    case iconMore = "FGValleyIconMore"
    case iconBack = "FGValleyIconBack"
    case iconPad = "FGValleyIconPad"
    case iconScreen = "FGValleyIconScreen"
    case iconFast = "FGValleyIconFast"
    case iconBrush = "FGValleyIconBrush"
    case iconGlobe = "FGValleyIconGlobe"
    case iconCloud = "FGValleyIconCloud"
    case iconSave = "FGValleyIconSave"
    case iconBox = "FGValleyIconBox"
    case iconInfo = "FGValleyIconInfo"
    case iconCamera = "FGValleyIconCamera"
    case iconMagnifier = "FGValleyIconMagnifier"
    case iconExit = "FGValleyIconExit"
    case iconStar = "FGValleyIconStar"
    case iconHeart = "FGValleyIconHeart"
    case iconTrophy = "FGValleyIconTrophy"
    case iconClock = "FGValleyIconClock"
    case iconEgg = "FGValleyIconEgg"
    case iconHouse = "FGValleyIconHouse"
    case iconFlag = "FGValleyIconFlag"
    case iconGrid = "FGValleyIconGrid"
    case iconRun = "FGValleyIconRun"
    case iconBag = "FGValleyIconBag"
    case iconPin = "FGValleyIconPin"
    case iconKeys = "FGValleyIconKeys"
    case iconCross = "FGValleyIconCross"
    case iconPause = "FGValleyIconPause"
    case iconUp = "FGValleyIconUp"
    case iconDown = "FGValleyIconDown"
    case iconRight = "FGValleyIconRight"
    case iconLeft = "FGValleyIconLeft"

    var size: CGSize {
        switch self {
        case .panoramaDay: CGSize(width: 1320, height: 280)
        case .meadowDay: CGSize(width: 256, height: 256)
        case .meadowEdgeDay: CGSize(width: 256, height: 24)
        case .soilDay: CGSize(width: 256, height: 256)
        case .soilEdgeDay: CGSize(width: 256, height: 32)
        case .pineTallDay: CGSize(width: 31, height: 49)
        case .pineDay: CGSize(width: 23, height: 35)
        case .pineSmallDay: CGSize(width: 17, height: 25)
        case .treeDay: CGSize(width: 44, height: 49)
        case .bushDay: CGSize(width: 32, height: 19)
        case .tuftDay: CGSize(width: 44, height: 11)
        case .tuftSmallDay: CGSize(width: 26, height: 12)
        case .pathDay: CGSize(width: 120, height: 60)
        case .smokeDay: CGSize(width: 20, height: 22)
        case .windowDay: CGSize(width: 74, height: 56)
        case .panoramaDusk: CGSize(width: 1320, height: 280)
        case .meadowDusk: CGSize(width: 256, height: 256)
        case .meadowEdgeDusk: CGSize(width: 256, height: 24)
        case .soilDusk: CGSize(width: 256, height: 256)
        case .soilEdgeDusk: CGSize(width: 256, height: 32)
        case .pineTallDusk: CGSize(width: 31, height: 49)
        case .pineDusk: CGSize(width: 23, height: 35)
        case .pineSmallDusk: CGSize(width: 17, height: 25)
        case .treeDusk: CGSize(width: 44, height: 49)
        case .bushDusk: CGSize(width: 32, height: 19)
        case .tuftDusk: CGSize(width: 44, height: 11)
        case .tuftSmallDusk: CGSize(width: 26, height: 12)
        case .pathDusk: CGSize(width: 120, height: 60)
        case .smokeDusk: CGSize(width: 20, height: 22)
        case .windowDusk: CGSize(width: 74, height: 56)
        case .panoramaNight: CGSize(width: 1320, height: 280)
        case .meadowNight: CGSize(width: 256, height: 256)
        case .meadowEdgeNight: CGSize(width: 256, height: 24)
        case .soilNight: CGSize(width: 256, height: 256)
        case .soilEdgeNight: CGSize(width: 256, height: 32)
        case .pineTallNight: CGSize(width: 31, height: 49)
        case .pineNight: CGSize(width: 23, height: 35)
        case .pineSmallNight: CGSize(width: 17, height: 25)
        case .treeNight: CGSize(width: 44, height: 49)
        case .bushNight: CGSize(width: 32, height: 19)
        case .tuftNight: CGSize(width: 44, height: 11)
        case .tuftSmallNight: CGSize(width: 26, height: 12)
        case .pathNight: CGSize(width: 120, height: 60)
        case .smokeNight: CGSize(width: 20, height: 22)
        case .windowNight: CGSize(width: 74, height: 56)
        case .houseDay: CGSize(width: 66, height: 62)
        case .houseNight: CGSize(width: 66, height: 62)
        case .fence: CGSize(width: 56, height: 16)
        case .fenceNight: CGSize(width: 56, height: 16)
        case .hero: CGSize(width: 32, height: 41)
        case .critter: CGSize(width: 24, height: 26)
        case .critterBlink: CGSize(width: 24, height: 26)
        case .tvSmall: CGSize(width: 160, height: 157)
        case .tvMedium: CGSize(width: 184, height: 175)
        case .tvLarge: CGSize(width: 220, height: 202)
        case .signpost: CGSize(width: 30, height: 30)
        case .lantern: CGSize(width: 11, height: 17)
        case .fossil: CGSize(width: 22, height: 16)
        case .bone: CGSize(width: 13, height: 6)
        case .crystal: CGSize(width: 11, height: 9)
        case .crystalPink: CGSize(width: 11, height: 9)
        case .root: CGSize(width: 26, height: 40)
        case .rootSmall: CGSize(width: 26, height: 26)
        case .stone: CGSize(width: 11, height: 8)
        case .stoneSmall: CGSize(width: 8, height: 6)
        case .stump: CGSize(width: 98, height: 26)
        case .awning: CGSize(width: 24, height: 23)
        case .shelf: CGSize(width: 256, height: 10)
        case .plank: CGSize(width: 256, height: 17)
        case .counter: CGSize(width: 256, height: 80)
        case .boards: CGSize(width: 126, height: 256)
        case .fire: CGSize(width: 16, height: 16)
        case .tent: CGSize(width: 84, height: 54)
        case .wallpaper: CGSize(width: 48, height: 32)
        case .wainscot: CGSize(width: 18, height: 15)
        case .floor: CGSize(width: 100, height: 36)
        case .lamp: CGSize(width: 16, height: 40)
        case .rug: CGSize(width: 110, height: 24)
        case .dresser: CGSize(width: 56, height: 30)
        case .console: CGSize(width: 30, height: 20)
        case .plant: CGSize(width: 24, height: 34)
        case .frameCritter: CGSize(width: 24, height: 26)
        case .frameValley: CGSize(width: 30, height: 24)
        case .roomWallDay: CGSize(width: 96, height: 64)
        case .roomSkirtingDay: CGSize(width: 32, height: 12)
        case .roomFloorDay: CGSize(width: 160, height: 44)
        case .roomWindowDay: CGSize(width: 88, height: 59)
        case .roomEdgeDay: CGSize(width: 256, height: 32)
        case .roomBackDay: CGSize(width: 256, height: 64)
        case .roomWallDusk: CGSize(width: 96, height: 64)
        case .roomSkirtingDusk: CGSize(width: 32, height: 12)
        case .roomFloorDusk: CGSize(width: 160, height: 44)
        case .roomWindowDusk: CGSize(width: 88, height: 59)
        case .roomEdgeDusk: CGSize(width: 256, height: 32)
        case .roomBackDusk: CGSize(width: 256, height: 64)
        case .roomWallNight: CGSize(width: 96, height: 64)
        case .roomSkirtingNight: CGSize(width: 32, height: 12)
        case .roomFloorNight: CGSize(width: 160, height: 44)
        case .roomWindowNight: CGSize(width: 88, height: 59)
        case .roomEdgeNight: CGSize(width: 256, height: 32)
        case .roomBackNight: CGSize(width: 256, height: 64)
        case .roomBed: CGSize(width: 140, height: 70)
        case .roomRug: CGSize(width: 196, height: 36)
        case .roomDrawers: CGSize(width: 64, height: 56)
        case .roomPost: CGSize(width: 8, height: 32)
        case .roomShelf: CGSize(width: 256, height: 10)
        case .roomStandSmall: CGSize(width: 188, height: 18)
        case .roomStandMedium: CGSize(width: 212, height: 18)
        case .roomStandLarge: CGSize(width: 252, height: 18)
        case .roomBedNight: CGSize(width: 140, height: 70)
        case .roomRugNight: CGSize(width: 196, height: 36)
        case .roomDrawersNight: CGSize(width: 64, height: 56)
        case .roomPostNight: CGSize(width: 8, height: 32)
        case .roomShelfNight: CGSize(width: 256, height: 10)
        case .roomStandSmallNight: CGSize(width: 188, height: 18)
        case .roomStandMediumNight: CGSize(width: 212, height: 18)
        case .roomStandLargeNight: CGSize(width: 252, height: 18)
        case .roomLights1: CGSize(width: 72, height: 16)
        case .roomLights2: CGSize(width: 72, height: 16)
        case .roomLights3: CGSize(width: 72, height: 16)
        case .roomLava1: CGSize(width: 13, height: 28)
        case .roomLava2: CGSize(width: 13, height: 28)
        case .roomLava3: CGSize(width: 13, height: 28)
        case .roomLava4: CGSize(width: 13, height: 28)
        case .roomEyesOpen: CGSize(width: 17, height: 5)
        case .roomEyesShut: CGSize(width: 17, height: 5)
        case .roomEyesSide: CGSize(width: 17, height: 5)
        case .roomPosterGiant: CGSize(width: 38, height: 51)
        case .roomPosterRocket: CGSize(width: 32, height: 43)
        case .roomPosterPad: CGSize(width: 32, height: 33)
        case .roomMap: CGSize(width: 46, height: 34)
        case .roomLamp: CGSize(width: 28, height: 104)
        case .roomSnack: CGSize(width: 28, height: 21)
        case .roomCases: CGSize(width: 44, height: 21)
        case .roomPot: CGSize(width: 36, height: 24)
        case .roomSkate: CGSize(width: 48, height: 13)
        case .roomCar: CGSize(width: 24, height: 12)
        case .roomSpare: CGSize(width: 30, height: 12)
        case .roomBag: CGSize(width: 34, height: 38)
        case .roomShade: CGSize(width: 8, height: 9)
        case .roomLight: CGSize(width: 8, height: 20)
        case .roomBooks1: CGSize(width: 36, height: 33)
        case .roomBooks2: CGSize(width: 43, height: 37)
        case .roomBooks3: CGSize(width: 42, height: 36)
        case .roomBooks4: CGSize(width: 38, height: 35)
        case .roomRobot: CGSize(width: 22, height: 25)
        case .roomGlobe: CGSize(width: 28, height: 34)
        case .roomCactus: CGSize(width: 22, height: 32)
        case .roomCup: CGSize(width: 26, height: 34)
        case .roomDino: CGSize(width: 28, height: 21)
        case .roomSnowGlobe: CGSize(width: 24, height: 27)
        case .roomPennant: CGSize(width: 34, height: 20)
        case .roomSnapshot: CGSize(width: 28, height: 28)
        case .roomClip: CGSize(width: 11, height: 13)
        case .roomSlate: CGSize(width: 256, height: 17)
        case .roomBookPile: CGSize(width: 98, height: 26)
        case .roomBunting: CGSize(width: 24, height: 23)
        case .roomFront: CGSize(width: 128, height: 80)
        case .roomBoards: CGSize(width: 126, height: 256)
        case .arcadeWallDay: CGSize(width: 64, height: 64)
        case .arcadeRailDay: CGSize(width: 64, height: 14)
        case .arcadePanelDay: CGSize(width: 32, height: 16)
        case .arcadeCarpetDay: CGSize(width: 128, height: 96)
        case .arcadeWindowDay: CGSize(width: 88, height: 58)
        case .arcadeEdgeDay: CGSize(width: 256, height: 32)
        case .arcadeBackDay: CGSize(width: 256, height: 64)
        case .arcadeWallDusk: CGSize(width: 64, height: 64)
        case .arcadeRailDusk: CGSize(width: 64, height: 14)
        case .arcadePanelDusk: CGSize(width: 32, height: 16)
        case .arcadeCarpetDusk: CGSize(width: 128, height: 96)
        case .arcadeWindowDusk: CGSize(width: 88, height: 58)
        case .arcadeEdgeDusk: CGSize(width: 256, height: 32)
        case .arcadeBackDusk: CGSize(width: 256, height: 64)
        case .arcadeWallNight: CGSize(width: 64, height: 64)
        case .arcadeRailNight: CGSize(width: 64, height: 14)
        case .arcadePanelNight: CGSize(width: 32, height: 16)
        case .arcadeCarpetNight: CGSize(width: 128, height: 96)
        case .arcadeWindowNight: CGSize(width: 88, height: 58)
        case .arcadeEdgeNight: CGSize(width: 256, height: 32)
        case .arcadeBackNight: CGSize(width: 256, height: 64)
        case .arcadePost: CGSize(width: 8, height: 32)
        case .arcadeShelf: CGSize(width: 256, height: 10)
        case .arcadeStageSmall: CGSize(width: 188, height: 18)
        case .arcadeStageMedium: CGSize(width: 212, height: 18)
        case .arcadeStageLarge: CGSize(width: 252, height: 18)
        case .arcadeBicho: CGSize(width: 46, height: 94)
        case .arcadeComet: CGSize(width: 46, height: 94)
        case .arcadeToast: CGSize(width: 46, height: 94)
        case .arcadeClawCase: CGSize(width: 64, height: 98)
        case .arcadePinball: CGSize(width: 54, height: 70)
        case .arcadeHockey: CGSize(width: 118, height: 46)
        case .arcadePostNight: CGSize(width: 8, height: 32)
        case .arcadeShelfNight: CGSize(width: 256, height: 10)
        case .arcadeStageSmallNight: CGSize(width: 188, height: 18)
        case .arcadeStageMediumNight: CGSize(width: 212, height: 18)
        case .arcadeStageLargeNight: CGSize(width: 252, height: 18)
        case .arcadeBichoNight: CGSize(width: 46, height: 94)
        case .arcadeCometNight: CGSize(width: 46, height: 94)
        case .arcadeToastNight: CGSize(width: 46, height: 94)
        case .arcadeClawCaseNight: CGSize(width: 64, height: 98)
        case .arcadePinballNight: CGSize(width: 54, height: 70)
        case .arcadeHockeyNight: CGSize(width: 118, height: 46)
        case .arcadeScreenBicho1: CGSize(width: 28, height: 22)
        case .arcadeScreenBicho2: CGSize(width: 28, height: 22)
        case .arcadeScreenBicho3: CGSize(width: 28, height: 22)
        case .arcadeScreenComet1: CGSize(width: 28, height: 22)
        case .arcadeScreenComet2: CGSize(width: 28, height: 22)
        case .arcadeScreenComet3: CGSize(width: 28, height: 22)
        case .arcadeScreenToast1: CGSize(width: 28, height: 22)
        case .arcadeScreenToast2: CGSize(width: 28, height: 22)
        case .arcadeScreenToast3: CGSize(width: 28, height: 22)
        case .arcadeSignOn: CGSize(width: 89, height: 24)
        case .arcadeSignHalf: CGSize(width: 89, height: 24)
        case .arcadeSignOff: CGSize(width: 89, height: 24)
        case .arcadeBulbs1: CGSize(width: 24, height: 5)
        case .arcadeBulbs2: CGSize(width: 24, height: 5)
        case .arcadeBulbs3: CGSize(width: 24, height: 5)
        case .arcadeBall1: CGSize(width: 23, height: 40)
        case .arcadeBall2: CGSize(width: 23, height: 40)
        case .arcadeClaw1: CGSize(width: 18, height: 14)
        case .arcadeClaw2: CGSize(width: 18, height: 20)
        case .arcadeClaw3: CGSize(width: 18, height: 26)
        case .arcadeClaw4: CGSize(width: 18, height: 40)
        case .arcadeClaw5: CGSize(width: 18, height: 34)
        case .arcadeClaw6: CGSize(width: 18, height: 28)
        case .arcadeStool: CGSize(width: 24, height: 32)
        case .arcadeSoda: CGSize(width: 16, height: 24)
        case .arcadeTickets: CGSize(width: 54, height: 14)
        case .arcadeCoins: CGSize(width: 24, height: 9)
        case .arcadeShade: CGSize(width: 8, height: 9)
        case .arcadeLight: CGSize(width: 8, height: 22)
        case .arcadePlush1: CGSize(width: 16, height: 14)
        case .arcadePlush2: CGSize(width: 16, height: 14)
        case .arcadePlush3: CGSize(width: 16, height: 14)
        case .arcadePlush4: CGSize(width: 16, height: 14)
        case .arcadePlushStar: CGSize(width: 20, height: 19)
        case .arcadeCapsules: CGSize(width: 40, height: 26)
        case .arcadeGumballs: CGSize(width: 26, height: 40)
        case .arcadeYoyo: CGSize(width: 20, height: 22)
        case .arcadeDuck: CGSize(width: 18, height: 16)
        case .arcadeSpring: CGSize(width: 28, height: 24)
        case .arcadeKeyring: CGSize(width: 36, height: 30)
        case .arcadeTokens: CGSize(width: 24, height: 27)
        case .arcadeBox1: CGSize(width: 24, height: 34)
        case .arcadeBox2: CGSize(width: 24, height: 34)
        case .arcadeArrow: CGSize(width: 34, height: 22)
        case .arcadeNeonStar: CGSize(width: 26, height: 26)
        case .arcadeBulb: CGSize(width: 17, height: 17)
        case .arcadeLightbox: CGSize(width: 256, height: 17)
        case .arcadePodium: CGSize(width: 98, height: 26)
        case .arcadeAwning: CGSize(width: 24, height: 23)
        case .arcadeFront: CGSize(width: 64, height: 80)
        case .arcadeBoards: CGSize(width: 126, height: 256)
        case .skyOrbDay: CGSize(width: 31, height: 31)
        case .skyCloudSmallDay: CGSize(width: 25, height: 8)
        case .skyCloudMediumDay: CGSize(width: 39, height: 14)
        case .skyCloudLargeDay: CGSize(width: 59, height: 22)
        case .skyOrbDusk: CGSize(width: 31, height: 31)
        case .skyCloudSmallDusk: CGSize(width: 25, height: 8)
        case .skyCloudMediumDusk: CGSize(width: 39, height: 14)
        case .skyCloudLargeDusk: CGSize(width: 59, height: 22)
        case .skyOrbNight: CGSize(width: 31, height: 31)
        case .skyCloudSmallNight: CGSize(width: 25, height: 8)
        case .skyCloudMediumNight: CGSize(width: 39, height: 14)
        case .skyCloudLargeNight: CGSize(width: 59, height: 22)
        case .beachSeaDay: CGSize(width: 256, height: 144)
        case .beachShallowsDay: CGSize(width: 256, height: 26)
        case .beachSandDay: CGSize(width: 256, height: 128)
        case .beachWetDay: CGSize(width: 256, height: 256)
        case .beachFoam1Day: CGSize(width: 128, height: 15)
        case .beachFoam2Day: CGSize(width: 128, height: 15)
        case .beachFoam3Day: CGSize(width: 128, height: 15)
        case .beachEdgeDay: CGSize(width: 256, height: 32)
        case .beachSeaDusk: CGSize(width: 256, height: 144)
        case .beachShallowsDusk: CGSize(width: 256, height: 26)
        case .beachSandDusk: CGSize(width: 256, height: 128)
        case .beachWetDusk: CGSize(width: 256, height: 256)
        case .beachFoam1Dusk: CGSize(width: 128, height: 15)
        case .beachFoam2Dusk: CGSize(width: 128, height: 15)
        case .beachFoam3Dusk: CGSize(width: 128, height: 15)
        case .beachEdgeDusk: CGSize(width: 256, height: 32)
        case .beachSeaNight: CGSize(width: 256, height: 144)
        case .beachShallowsNight: CGSize(width: 256, height: 26)
        case .beachSandNight: CGSize(width: 256, height: 128)
        case .beachWetNight: CGSize(width: 256, height: 256)
        case .beachFoam1Night: CGSize(width: 128, height: 15)
        case .beachFoam2Night: CGSize(width: 128, height: 15)
        case .beachFoam3Night: CGSize(width: 128, height: 15)
        case .beachEdgeNight: CGSize(width: 256, height: 32)
        case .beachPalmTallDay: CGSize(width: 100, height: 176)
        case .beachPalmTallDusk: CGSize(width: 100, height: 176)
        case .beachPalmTallNight: CGSize(width: 100, height: 176)
        case .beachPalmSmallDay: CGSize(width: 84, height: 112)
        case .beachPalmSmallDusk: CGSize(width: 84, height: 112)
        case .beachPalmSmallNight: CGSize(width: 84, height: 112)
        case .beachIslandDay: CGSize(width: 66, height: 42)
        case .beachIslandDusk: CGSize(width: 66, height: 42)
        case .beachIslandNight: CGSize(width: 66, height: 42)
        case .beachCastleDay: CGSize(width: 64, height: 46)
        case .beachCastleDusk: CGSize(width: 64, height: 46)
        case .beachCastleNight: CGSize(width: 64, height: 46)
        case .beachParasolDay: CGSize(width: 86, height: 74)
        case .beachParasolDusk: CGSize(width: 86, height: 74)
        case .beachParasolNight: CGSize(width: 86, height: 74)
        case .beachSurfDay: CGSize(width: 44, height: 76)
        case .beachSurfDusk: CGSize(width: 44, height: 76)
        case .beachSurfNight: CGSize(width: 44, height: 76)
        case .beachChairDay: CGSize(width: 48, height: 42)
        case .beachChairDusk: CGSize(width: 48, height: 42)
        case .beachChairNight: CGSize(width: 48, height: 42)
        case .beachRaftSmall: CGSize(width: 188, height: 18)
        case .beachRaftSmallNight: CGSize(width: 188, height: 18)
        case .beachRaftMedium: CGSize(width: 212, height: 18)
        case .beachRaftMediumNight: CGSize(width: 212, height: 18)
        case .beachRaftLarge: CGSize(width: 252, height: 18)
        case .beachRaftLargeNight: CGSize(width: 252, height: 18)
        case .beachShelf: CGSize(width: 256, height: 10)
        case .beachShelfNight: CGSize(width: 256, height: 10)
        case .beachTuft: CGSize(width: 26, height: 17)
        case .beachTuftNight: CGSize(width: 26, height: 17)
        case .beachBeam1: CGSize(width: 84, height: 13)
        case .beachBeam2: CGSize(width: 84, height: 13)
        case .beachGull1: CGSize(width: 13, height: 5)
        case .beachGull2: CGSize(width: 13, height: 5)
        case .beachCrab1: CGSize(width: 15, height: 12)
        case .beachCrab2: CGSize(width: 15, height: 12)
        case .beachBall: CGSize(width: 21, height: 21)
        case .beachBucket: CGSize(width: 34, height: 24)
        case .beachStar: CGSize(width: 15, height: 14)
        case .beachStarBig: CGSize(width: 21, height: 20)
        case .beachScallop: CGSize(width: 19, height: 17)
        case .beachConch: CGSize(width: 28, height: 22)
        case .beachMessage: CGSize(width: 40, height: 14)
        case .beachCoconut: CGSize(width: 26, height: 34)
        case .beachBuoy: CGSize(width: 26, height: 39)
        case .beachLighthouse: CGSize(width: 22, height: 45)
        case .beachGoggles: CGSize(width: 35, height: 25)
        case .beachRing: CGSize(width: 31, height: 31)
        case .beachAnchor: CGSize(width: 33, height: 37)
        case .beachShades: CGSize(width: 29, height: 11)
        case .beachShip: CGSize(width: 45, height: 21)
        case .beachTreasure: CGSize(width: 78, height: 60)
        case .beachShade: CGSize(width: 8, height: 9)
        case .beachFloat: CGSize(width: 19, height: 26)
        case .beachBoard: CGSize(width: 256, height: 17)
        case .beachCrate: CGSize(width: 98, height: 26)
        case .beachAwning: CGSize(width: 24, height: 23)
        case .beachCounter: CGSize(width: 64, height: 80)
        case .beachBoards: CGSize(width: 126, height: 256)
        case .cabinWallDay: CGSize(width: 256, height: 64)
        case .cabinFloorDay: CGSize(width: 256, height: 64)
        case .cabinFootingDay: CGSize(width: 64, height: 9)
        case .cabinWindowDay: CGSize(width: 84, height: 62)
        case .cabinIceDay: CGSize(width: 256, height: 256)
        case .cabinEdgeDay: CGSize(width: 256, height: 32)
        case .cabinWallDusk: CGSize(width: 256, height: 64)
        case .cabinFloorDusk: CGSize(width: 256, height: 64)
        case .cabinFootingDusk: CGSize(width: 64, height: 9)
        case .cabinWindowDusk: CGSize(width: 84, height: 62)
        case .cabinIceDusk: CGSize(width: 256, height: 256)
        case .cabinEdgeDusk: CGSize(width: 256, height: 32)
        case .cabinWallNight: CGSize(width: 256, height: 64)
        case .cabinFloorNight: CGSize(width: 256, height: 64)
        case .cabinFootingNight: CGSize(width: 64, height: 9)
        case .cabinWindowNight: CGSize(width: 84, height: 62)
        case .cabinIceNight: CGSize(width: 256, height: 256)
        case .cabinEdgeNight: CGSize(width: 256, height: 32)
        case .cabinHearth: CGSize(width: 108, height: 124)
        case .cabinHearthNight: CGSize(width: 108, height: 124)
        case .cabinChimney: CGSize(width: 72, height: 60)
        case .cabinChimneyNight: CGSize(width: 72, height: 60)
        case .cabinSkis: CGSize(width: 40, height: 96)
        case .cabinSkisNight: CGSize(width: 40, height: 96)
        case .cabinWoodpile: CGSize(width: 60, height: 50)
        case .cabinWoodpileNight: CGSize(width: 60, height: 50)
        case .cabinArmchair: CGSize(width: 62, height: 58)
        case .cabinArmchairNight: CGSize(width: 62, height: 58)
        case .cabinRug: CGSize(width: 196, height: 36)
        case .cabinRugNight: CGSize(width: 196, height: 36)
        case .cabinClock: CGSize(width: 28, height: 46)
        case .cabinClockNight: CGSize(width: 28, height: 46)
        case .cabinBenchSmall: CGSize(width: 188, height: 18)
        case .cabinBenchSmallNight: CGSize(width: 188, height: 18)
        case .cabinBenchMedium: CGSize(width: 212, height: 18)
        case .cabinBenchMediumNight: CGSize(width: 212, height: 18)
        case .cabinBenchLarge: CGSize(width: 252, height: 18)
        case .cabinBenchLargeNight: CGSize(width: 252, height: 18)
        case .cabinShelf: CGSize(width: 256, height: 10)
        case .cabinShelfNight: CGSize(width: 256, height: 10)
        case .cabinSnow1: CGSize(width: 72, height: 44)
        case .cabinSnow2: CGSize(width: 72, height: 44)
        case .cabinSnow3: CGSize(width: 72, height: 44)
        case .cabinSnow4: CGSize(width: 72, height: 44)
        case .cabinSnow5: CGSize(width: 72, height: 44)
        case .cabinFire1: CGSize(width: 36, height: 34)
        case .cabinFire2: CGSize(width: 36, height: 34)
        case .cabinFire3: CGSize(width: 36, height: 34)
        case .cabinFire4: CGSize(width: 36, height: 34)
        case .cabinPendulum1: CGSize(width: 13, height: 14)
        case .cabinPendulum2: CGSize(width: 13, height: 14)
        case .cabinPendulum3: CGSize(width: 13, height: 14)
        case .cabinCocoa: CGSize(width: 23, height: 23)
        case .cabinMittens: CGSize(width: 30, height: 23)
        case .cabinSkate: CGSize(width: 29, height: 28)
        case .cabinSnowman: CGSize(width: 33, height: 40)
        case .cabinGift: CGSize(width: 24, height: 26)
        case .cabinCone: CGSize(width: 18, height: 25)
        case .cabinSled: CGSize(width: 44, height: 20)
        case .cabinLantern: CGSize(width: 18, height: 31)
        case .cabinGinger: CGSize(width: 31, height: 32)
        case .cabinHat: CGSize(width: 27, height: 26)
        case .cabinOwl: CGSize(width: 16, height: 16)
        case .cabinCrystal: CGSize(width: 30, height: 26)
        case .cabinCrystalBig: CGSize(width: 52, height: 48)
        case .cabinCrystalPink: CGSize(width: 34, height: 30)
        case .cabinFrozen: CGSize(width: 98, height: 76)
        case .cabinShade: CGSize(width: 8, height: 9)
        case .cabinBoard: CGSize(width: 256, height: 17)
        case .cabinBlock: CGSize(width: 98, height: 26)
        case .cabinAwning: CGSize(width: 24, height: 23)
        case .cabinCounter: CGSize(width: 64, height: 80)
        case .cabinBoards: CGSize(width: 126, height: 256)
        case .campFarDay: CGSize(width: 256, height: 64)
        case .campWoodsDay: CGSize(width: 256, height: 78)
        case .campMeadowDay: CGSize(width: 256, height: 128)
        case .campEarthDay: CGSize(width: 256, height: 256)
        case .campEdgeDay: CGSize(width: 256, height: 32)
        case .campPineDay: CGSize(width: 75, height: 119)
        case .campPineSmallDay: CGSize(width: 47, height: 73)
        case .campBushDay: CGSize(width: 40, height: 23)
        case .campTuftDay: CGSize(width: 22, height: 14)
        case .campTentDay: CGSize(width: 112, height: 70)
        case .campRingDay: CGSize(width: 56, height: 20)
        case .campSeatDay: CGSize(width: 54, height: 20)
        case .campPackDay: CGSize(width: 34, height: 37)
        case .campTelescopeDay: CGSize(width: 47, height: 59)
        case .campPostDay: CGSize(width: 24, height: 65)
        case .campSlabSmallDay: CGSize(width: 188, height: 18)
        case .campSlabMediumDay: CGSize(width: 212, height: 18)
        case .campSlabLargeDay: CGSize(width: 252, height: 18)
        case .campOwlDay: CGSize(width: 16, height: 16)
        case .campOwlAsleepDay: CGSize(width: 16, height: 16)
        case .campFarDusk: CGSize(width: 256, height: 64)
        case .campWoodsDusk: CGSize(width: 256, height: 78)
        case .campMeadowDusk: CGSize(width: 256, height: 128)
        case .campEarthDusk: CGSize(width: 256, height: 256)
        case .campEdgeDusk: CGSize(width: 256, height: 32)
        case .campPineDusk: CGSize(width: 75, height: 119)
        case .campPineSmallDusk: CGSize(width: 47, height: 73)
        case .campBushDusk: CGSize(width: 40, height: 23)
        case .campTuftDusk: CGSize(width: 22, height: 14)
        case .campTentDusk: CGSize(width: 112, height: 70)
        case .campRingDusk: CGSize(width: 56, height: 20)
        case .campSeatDusk: CGSize(width: 54, height: 20)
        case .campPackDusk: CGSize(width: 34, height: 37)
        case .campTelescopeDusk: CGSize(width: 47, height: 59)
        case .campPostDusk: CGSize(width: 24, height: 65)
        case .campSlabSmallDusk: CGSize(width: 188, height: 18)
        case .campSlabMediumDusk: CGSize(width: 212, height: 18)
        case .campSlabLargeDusk: CGSize(width: 252, height: 18)
        case .campOwlDusk: CGSize(width: 16, height: 16)
        case .campOwlAsleepDusk: CGSize(width: 16, height: 16)
        case .campFarNight: CGSize(width: 256, height: 64)
        case .campWoodsNight: CGSize(width: 256, height: 78)
        case .campMeadowNight: CGSize(width: 256, height: 128)
        case .campEarthNight: CGSize(width: 256, height: 256)
        case .campEdgeNight: CGSize(width: 256, height: 32)
        case .campPineNight: CGSize(width: 75, height: 119)
        case .campPineSmallNight: CGSize(width: 47, height: 73)
        case .campBushNight: CGSize(width: 40, height: 23)
        case .campTuftNight: CGSize(width: 22, height: 14)
        case .campTentNight: CGSize(width: 112, height: 70)
        case .campRingNight: CGSize(width: 56, height: 20)
        case .campSeatNight: CGSize(width: 54, height: 20)
        case .campPackNight: CGSize(width: 34, height: 37)
        case .campTelescopeNight: CGSize(width: 47, height: 59)
        case .campPostNight: CGSize(width: 24, height: 65)
        case .campSlabSmallNight: CGSize(width: 188, height: 18)
        case .campSlabMediumNight: CGSize(width: 212, height: 18)
        case .campSlabLargeNight: CGSize(width: 252, height: 18)
        case .campOwlNight: CGSize(width: 16, height: 16)
        case .campOwlAsleepNight: CGSize(width: 16, height: 16)
        case .campFire1: CGSize(width: 26, height: 34)
        case .campFire2: CGSize(width: 26, height: 34)
        case .campFire3: CGSize(width: 26, height: 34)
        case .campFire4: CGSize(width: 26, height: 34)
        case .campFlies1: CGSize(width: 44, height: 30)
        case .campFlies2: CGSize(width: 44, height: 30)
        case .campFlies3: CGSize(width: 44, height: 30)
        case .campFlies4: CGSize(width: 44, height: 30)
        case .campWish1: CGSize(width: 40, height: 20)
        case .campWish2: CGSize(width: 40, height: 20)
        case .campWish3: CGSize(width: 40, height: 20)
        case .campShelf: CGSize(width: 256, height: 10)
        case .campShelfNight: CGSize(width: 256, height: 10)
        case .campBoard: CGSize(width: 256, height: 17)
        case .campCounter: CGSize(width: 64, height: 80)
        case .campAwning: CGSize(width: 24, height: 23)
        case .campCrate: CGSize(width: 98, height: 26)
        case .campCanvas: CGSize(width: 126, height: 256)
        case .campShade: CGSize(width: 8, height: 9)
        case .campJar: CGSize(width: 16, height: 26)
        case .campCompass: CGSize(width: 25, height: 29)
        case .campMap: CGSize(width: 32, height: 22)
        case .campBoots: CGSize(width: 33, height: 26)
        case .campTorch: CGSize(width: 32, height: 16)
        case .campKettle: CGSize(width: 30, height: 27)
        case .campUkulele: CGSize(width: 19, height: 45)
        case .campBinoculars: CGSize(width: 29, height: 23)
        case .campAcorn: CGSize(width: 19, height: 23)
        case .campHedgehog: CGSize(width: 32, height: 22)
        case .campRadio: CGSize(width: 34, height: 27)
        case .campCanteen: CGSize(width: 23, height: 28)
        case .campMushroom: CGSize(width: 33, height: 20)
        case .campToadstool: CGSize(width: 21, height: 16)
        case .campDen: CGSize(width: 128, height: 76)
        case .roofFarDay: CGSize(width: 256, height: 128)
        case .roofNearDay: CGSize(width: 256, height: 118)
        case .roofBricksDay: CGSize(width: 256, height: 256)
        case .roofEdgeDay: CGSize(width: 256, height: 32)
        case .roofTowerDay: CGSize(width: 70, height: 152)
        case .roofTerraceDay: CGSize(width: 256, height: 64)
        case .roofParapetDay: CGSize(width: 256, height: 44)
        case .roofTankDay: CGSize(width: 62, height: 96)
        case .roofAerialDay: CGSize(width: 40, height: 92)
        case .roofCoolerDay: CGSize(width: 48, height: 36)
        case .roofChimneyDay: CGSize(width: 36, height: 58)
        case .roofJungleDay: CGSize(width: 64, height: 37)
        case .roofPoleDay: CGSize(width: 18, height: 64)
        case .roofClothes1Day: CGSize(width: 82, height: 42)
        case .roofClothes2Day: CGSize(width: 82, height: 42)
        case .roofClothes3Day: CGSize(width: 82, height: 42)
        case .roofFarDusk: CGSize(width: 256, height: 128)
        case .roofNearDusk: CGSize(width: 256, height: 118)
        case .roofBricksDusk: CGSize(width: 256, height: 256)
        case .roofEdgeDusk: CGSize(width: 256, height: 32)
        case .roofTowerDusk: CGSize(width: 70, height: 152)
        case .roofTerraceDusk: CGSize(width: 256, height: 64)
        case .roofParapetDusk: CGSize(width: 256, height: 44)
        case .roofTankDusk: CGSize(width: 62, height: 96)
        case .roofAerialDusk: CGSize(width: 40, height: 92)
        case .roofCoolerDusk: CGSize(width: 48, height: 36)
        case .roofChimneyDusk: CGSize(width: 36, height: 58)
        case .roofJungleDusk: CGSize(width: 64, height: 37)
        case .roofPoleDusk: CGSize(width: 18, height: 64)
        case .roofClothes1Dusk: CGSize(width: 82, height: 42)
        case .roofClothes2Dusk: CGSize(width: 82, height: 42)
        case .roofClothes3Dusk: CGSize(width: 82, height: 42)
        case .roofFarNight: CGSize(width: 256, height: 128)
        case .roofNearNight: CGSize(width: 256, height: 118)
        case .roofBricksNight: CGSize(width: 256, height: 256)
        case .roofEdgeNight: CGSize(width: 256, height: 32)
        case .roofTowerNight: CGSize(width: 70, height: 152)
        case .roofTerraceNight: CGSize(width: 256, height: 64)
        case .roofParapetNight: CGSize(width: 256, height: 44)
        case .roofTankNight: CGSize(width: 62, height: 96)
        case .roofAerialNight: CGSize(width: 40, height: 92)
        case .roofCoolerNight: CGSize(width: 48, height: 36)
        case .roofChimneyNight: CGSize(width: 36, height: 58)
        case .roofJungleNight: CGSize(width: 64, height: 37)
        case .roofPoleNight: CGSize(width: 18, height: 64)
        case .roofClothes1Night: CGSize(width: 82, height: 42)
        case .roofClothes2Night: CGSize(width: 82, height: 42)
        case .roofClothes3Night: CGSize(width: 82, height: 42)
        case .roofPalletSmall: CGSize(width: 188, height: 18)
        case .roofPalletSmallNight: CGSize(width: 188, height: 18)
        case .roofPalletMedium: CGSize(width: 212, height: 18)
        case .roofPalletMediumNight: CGSize(width: 212, height: 18)
        case .roofPalletLarge: CGSize(width: 252, height: 18)
        case .roofPalletLargeNight: CGSize(width: 252, height: 18)
        case .roofNeonOn: CGSize(width: 70, height: 30)
        case .roofNeonOff: CGSize(width: 70, height: 30)
        case .roofCat1: CGSize(width: 32, height: 26)
        case .roofCat2: CGSize(width: 32, height: 26)
        case .roofCat3: CGSize(width: 32, height: 26)
        case .roofPane1: CGSize(width: 58, height: 66)
        case .roofPane2: CGSize(width: 58, height: 66)
        case .roofPane3: CGSize(width: 58, height: 66)
        case .roofPane4: CGSize(width: 58, height: 66)
        case .roofShelf: CGSize(width: 256, height: 10)
        case .roofShelfNight: CGSize(width: 256, height: 10)
        case .roofShade: CGSize(width: 8, height: 9)
        case .roofBoard: CGSize(width: 256, height: 17)
        case .roofCounter: CGSize(width: 64, height: 80)
        case .roofAwning: CGSize(width: 24, height: 23)
        case .roofVent: CGSize(width: 98, height: 26)
        case .roofShutter: CGSize(width: 126, height: 256)
        case .roofBulb: CGSize(width: 11, height: 17)
        case .roofNumber: CGSize(width: 20, height: 22)
        case .roofBasket: CGSize(width: 23, height: 29)
        case .roofSconce: CGSize(width: 17, height: 20)
        case .roofCactus: CGSize(width: 21, height: 35)
        case .roofGeranium: CGSize(width: 23, height: 32)
        case .roofPigeon: CGSize(width: 26, height: 21)
        case .roofCan: CGSize(width: 32, height: 21)
        case .roofBirdhouse: CGSize(width: 27, height: 32)
        case .roofSkateboard: CGSize(width: 42, height: 15)
        case .roofCone: CGSize(width: 23, height: 25)
        case .roofCoffee: CGSize(width: 17, height: 25)
        case .roofPizza: CGSize(width: 38, height: 24)
        case .roofTaxi: CGSize(width: 41, height: 25)
        case .roofHeadphones: CGSize(width: 29, height: 25)
        case .roofCamera: CGSize(width: 33, height: 24)
        case .roofSkate: CGSize(width: 26, height: 28)
        case .shipPlanetDay: CGSize(width: 84, height: 84)
        case .shipMoonDay: CGSize(width: 15, height: 15)
        case .shipHullDay: CGSize(width: 256, height: 256)
        case .shipEdgeDay: CGSize(width: 256, height: 32)
        case .shipBulkheadDay: CGSize(width: 256, height: 66)
        case .shipCeilingDay: CGSize(width: 256, height: 15)
        case .shipDeckDay: CGSize(width: 256, height: 64)
        case .shipRibDay: CGSize(width: 10, height: 32)
        case .shipPlanetDusk: CGSize(width: 128, height: 84)
        case .shipMoonDusk: CGSize(width: 15, height: 15)
        case .shipHullDusk: CGSize(width: 256, height: 256)
        case .shipEdgeDusk: CGSize(width: 256, height: 32)
        case .shipBulkheadDusk: CGSize(width: 256, height: 66)
        case .shipCeilingDusk: CGSize(width: 256, height: 15)
        case .shipDeckDusk: CGSize(width: 256, height: 64)
        case .shipRibDusk: CGSize(width: 10, height: 32)
        case .shipPlanetNight: CGSize(width: 84, height: 84)
        case .shipMoonNight: CGSize(width: 15, height: 15)
        case .shipHullNight: CGSize(width: 256, height: 256)
        case .shipEdgeNight: CGSize(width: 256, height: 32)
        case .shipBulkheadNight: CGSize(width: 256, height: 66)
        case .shipCeilingNight: CGSize(width: 256, height: 15)
        case .shipDeckNight: CGSize(width: 256, height: 64)
        case .shipRibNight: CGSize(width: 10, height: 32)
        case .shipTube: CGSize(width: 38, height: 84)
        case .shipTubeNight: CGSize(width: 38, height: 84)
        case .shipSuit: CGSize(width: 42, height: 80)
        case .shipSuitNight: CGSize(width: 42, height: 80)
        case .shipSeat: CGSize(width: 52, height: 64)
        case .shipSeatNight: CGSize(width: 52, height: 64)
        case .shipCrates: CGSize(width: 64, height: 50)
        case .shipCratesNight: CGSize(width: 64, height: 50)
        case .shipProjector: CGSize(width: 50, height: 18)
        case .shipProjectorNight: CGSize(width: 50, height: 18)
        case .shipPodiumSmall: CGSize(width: 188, height: 18)
        case .shipPodiumSmallNight: CGSize(width: 188, height: 18)
        case .shipPodiumMedium: CGSize(width: 212, height: 18)
        case .shipPodiumMediumNight: CGSize(width: 212, height: 18)
        case .shipPodiumLarge: CGSize(width: 252, height: 18)
        case .shipPodiumLargeNight: CGSize(width: 252, height: 18)
        case .shipRack: CGSize(width: 256, height: 10)
        case .shipRackNight: CGSize(width: 256, height: 10)
        case .shipBubbles1: CGSize(width: 22, height: 52)
        case .shipBubbles2: CGSize(width: 22, height: 52)
        case .shipBubbles3: CGSize(width: 22, height: 52)
        case .shipHologram1: CGSize(width: 44, height: 50)
        case .shipHologram2: CGSize(width: 44, height: 50)
        case .shipHologram3: CGSize(width: 44, height: 50)
        case .shipHologram4: CGSize(width: 44, height: 50)
        case .shipSweeper1: CGSize(width: 30, height: 24)
        case .shipSweeper2: CGSize(width: 30, height: 24)
        case .shipSweeper3: CGSize(width: 30, height: 24)
        case .shipSweeper4: CGSize(width: 30, height: 24)
        case .shipShuttle1: CGSize(width: 20, height: 9)
        case .shipShuttle2: CGSize(width: 20, height: 9)
        case .shipShade: CGSize(width: 8, height: 9)
        case .shipBoard: CGSize(width: 256, height: 17)
        case .shipCounter: CGSize(width: 64, height: 80)
        case .shipSide: CGSize(width: 126, height: 256)
        case .shipPad: CGSize(width: 98, height: 26)
        case .shipLamp: CGSize(width: 11, height: 17)
        case .shipAwning: CGSize(width: 24, height: 23)
        case .shipReactor: CGSize(width: 114, height: 82)
        case .shipStowaway: CGSize(width: 62, height: 52)
        case .shipPort: CGSize(width: 25, height: 25)
        case .shipValve: CGSize(width: 30, height: 30)
        case .shipGauge: CGSize(width: 26, height: 26)
        case .shipRocket: CGSize(width: 26, height: 40)
        case .shipHelmet: CGSize(width: 34, height: 30)
        case .shipMoonRock: CGSize(width: 30, height: 30)
        case .shipFood: CGSize(width: 22, height: 30)
        case .shipSatellite: CGSize(width: 46, height: 26)
        case .shipCell: CGSize(width: 18, height: 32)
        case .shipDisks: CGSize(width: 23, height: 22)
        case .shipSprout: CGSize(width: 26, height: 34)
        case .shipSpecimen: CGSize(width: 26, height: 36)
        case .seaFarDay: CGSize(width: 256, height: 104)
        case .seaNearDay: CGSize(width: 256, height: 104)
        case .seaRaysDay: CGSize(width: 256, height: 120)
        case .seaWhaleDay: CGSize(width: 101, height: 40)
        case .seaRiseDay: CGSize(width: 256, height: 22)
        case .seaReefDay: CGSize(width: 256, height: 256)
        case .seaEdgeDay: CGSize(width: 256, height: 32)
        case .seaFarDusk: CGSize(width: 256, height: 104)
        case .seaNearDusk: CGSize(width: 256, height: 104)
        case .seaRaysDusk: CGSize(width: 256, height: 120)
        case .seaWhaleDusk: CGSize(width: 101, height: 40)
        case .seaRiseDusk: CGSize(width: 256, height: 22)
        case .seaReefDusk: CGSize(width: 256, height: 256)
        case .seaEdgeDusk: CGSize(width: 256, height: 32)
        case .seaFarNight: CGSize(width: 256, height: 104)
        case .seaNearNight: CGSize(width: 256, height: 104)
        case .seaRaysNight: CGSize(width: 256, height: 120)
        case .seaWhaleNight: CGSize(width: 101, height: 40)
        case .seaRiseNight: CGSize(width: 256, height: 22)
        case .seaReefNight: CGSize(width: 256, height: 256)
        case .seaEdgeNight: CGSize(width: 256, height: 32)
        case .seaBedDay: CGSize(width: 256, height: 64)
        case .seaBedDusk: CGSize(width: 256, height: 64)
        case .seaBedNight: CGSize(width: 256, height: 64)
        case .seaWreckDay: CGSize(width: 178, height: 134)
        case .seaWreckDusk: CGSize(width: 178, height: 134)
        case .seaWreckNight: CGSize(width: 178, height: 134)
        case .seaRocksDay: CGSize(width: 58, height: 38)
        case .seaRocksDusk: CGSize(width: 58, height: 38)
        case .seaRocksNight: CGSize(width: 58, height: 38)
        case .seaFanDay: CGSize(width: 33, height: 41)
        case .seaFanDusk: CGSize(width: 33, height: 41)
        case .seaFanNight: CGSize(width: 33, height: 41)
        case .seaPipesDay: CGSize(width: 31, height: 38)
        case .seaPipesDusk: CGSize(width: 31, height: 38)
        case .seaPipesNight: CGSize(width: 31, height: 38)
        case .seaBrainDay: CGSize(width: 37, height: 24)
        case .seaBrainDusk: CGSize(width: 37, height: 24)
        case .seaBrainNight: CGSize(width: 37, height: 24)
        case .seaWeeds1Day: CGSize(width: 44, height: 96)
        case .seaWeeds1Dusk: CGSize(width: 44, height: 96)
        case .seaWeeds1Night: CGSize(width: 44, height: 96)
        case .seaWeeds2Day: CGSize(width: 44, height: 96)
        case .seaWeeds2Dusk: CGSize(width: 44, height: 96)
        case .seaWeeds2Night: CGSize(width: 44, height: 96)
        case .seaWeeds3Day: CGSize(width: 44, height: 96)
        case .seaWeeds3Dusk: CGSize(width: 44, height: 96)
        case .seaWeeds3Night: CGSize(width: 44, height: 96)
        case .seaWeeds4Day: CGSize(width: 44, height: 96)
        case .seaWeeds4Dusk: CGSize(width: 44, height: 96)
        case .seaWeeds4Night: CGSize(width: 44, height: 96)
        case .seaAmphora: CGSize(width: 25, height: 42)
        case .seaCoffer: CGSize(width: 54, height: 43)
        case .seaCofferNight: CGSize(width: 54, height: 43)
        case .seaPodiumSmall: CGSize(width: 188, height: 18)
        case .seaPodiumSmallNight: CGSize(width: 188, height: 18)
        case .seaPodiumMedium: CGSize(width: 212, height: 18)
        case .seaPodiumMediumNight: CGSize(width: 212, height: 18)
        case .seaPodiumLarge: CGSize(width: 252, height: 18)
        case .seaPodiumLargeNight: CGSize(width: 252, height: 18)
        case .seaShelf: CGSize(width: 256, height: 10)
        case .seaShelfNight: CGSize(width: 256, height: 10)
        case .seaJelly1: CGSize(width: 30, height: 44)
        case .seaAir1: CGSize(width: 20, height: 78)
        case .seaClam1: CGSize(width: 48, height: 40)
        case .seaJelly2: CGSize(width: 30, height: 44)
        case .seaAir2: CGSize(width: 20, height: 78)
        case .seaClam2: CGSize(width: 48, height: 40)
        case .seaJelly3: CGSize(width: 30, height: 44)
        case .seaAir3: CGSize(width: 20, height: 78)
        case .seaClam3: CGSize(width: 48, height: 40)
        case .seaShoal1: CGSize(width: 56, height: 34)
        case .seaShoal2: CGSize(width: 56, height: 34)
        case .seaShade: CGSize(width: 8, height: 9)
        case .seaBoard: CGSize(width: 256, height: 17)
        case .seaCounter: CGSize(width: 64, height: 80)
        case .seaAwning: CGSize(width: 24, height: 23)
        case .seaStand: CGSize(width: 98, height: 26)
        case .seaSide: CGSize(width: 126, height: 256)
        case .seaLamp: CGSize(width: 13, height: 18)
        case .seaOctopus: CGSize(width: 136, height: 85)
        case .seaHorse: CGSize(width: 20, height: 38)
        case .seaPuffer: CGSize(width: 32, height: 29)
        case .seaDiver: CGSize(width: 29, height: 34)
        case .seaSubmarine: CGSize(width: 43, height: 31)
        case .seaGoblet: CGSize(width: 15, height: 28)
        case .seaPlate: CGSize(width: 27, height: 27)
        case .seaWheel: CGSize(width: 30, height: 30)
        case .gardenFarDay: CGSize(width: 256, height: 96)
        case .gardenStonesDay: CGSize(width: 256, height: 256)
        case .gardenEdgeDay: CGSize(width: 256, height: 32)
        case .gardenFarDusk: CGSize(width: 256, height: 96)
        case .gardenStonesDusk: CGSize(width: 256, height: 256)
        case .gardenEdgeDusk: CGSize(width: 256, height: 32)
        case .gardenFarNight: CGSize(width: 256, height: 96)
        case .gardenStonesNight: CGSize(width: 256, height: 256)
        case .gardenEdgeNight: CGSize(width: 256, height: 32)
        case .gardenPagodaDay: CGSize(width: 92, height: 148)
        case .gardenPagodaDusk: CGSize(width: 92, height: 148)
        case .gardenPagodaNight: CGSize(width: 92, height: 148)
        case .gardenCherryDay: CGSize(width: 176, height: 196)
        case .gardenCherryDusk: CGSize(width: 176, height: 196)
        case .gardenCherryNight: CGSize(width: 176, height: 196)
        case .gardenFenceDay: CGSize(width: 256, height: 46)
        case .gardenFenceDusk: CGSize(width: 256, height: 46)
        case .gardenFenceNight: CGSize(width: 256, height: 46)
        case .gardenHedgeDay: CGSize(width: 256, height: 18)
        case .gardenHedgeDusk: CGSize(width: 256, height: 18)
        case .gardenHedgeNight: CGSize(width: 256, height: 18)
        case .gardenPatioDay: CGSize(width: 256, height: 64)
        case .gardenPatioDusk: CGSize(width: 256, height: 64)
        case .gardenPatioNight: CGSize(width: 256, height: 64)
        case .gardenLanternDay: CGSize(width: 36, height: 68)
        case .gardenLanternDusk: CGSize(width: 36, height: 68)
        case .gardenLanternNight: CGSize(width: 36, height: 68)
        case .gardenBridgeDay: CGSize(width: 120, height: 54)
        case .gardenBridgeDusk: CGSize(width: 120, height: 54)
        case .gardenBridgeNight: CGSize(width: 120, height: 54)
        case .gardenBonsaiDay: CGSize(width: 48, height: 46)
        case .gardenBonsaiDusk: CGSize(width: 48, height: 46)
        case .gardenBonsaiNight: CGSize(width: 48, height: 46)
        case .gardenBouldersDay: CGSize(width: 59, height: 35)
        case .gardenBouldersDusk: CGSize(width: 59, height: 35)
        case .gardenBouldersNight: CGSize(width: 59, height: 35)
        case .gardenSpout1Day: CGSize(width: 64, height: 52)
        case .gardenSpout1Dusk: CGSize(width: 64, height: 52)
        case .gardenSpout1Night: CGSize(width: 64, height: 52)
        case .gardenSpout2Day: CGSize(width: 64, height: 52)
        case .gardenSpout2Dusk: CGSize(width: 64, height: 52)
        case .gardenSpout2Night: CGSize(width: 64, height: 52)
        case .gardenSpout3Day: CGSize(width: 64, height: 52)
        case .gardenSpout3Dusk: CGSize(width: 64, height: 52)
        case .gardenSpout3Night: CGSize(width: 64, height: 52)
        case .gardenStepSmall: CGSize(width: 188, height: 18)
        case .gardenStepSmallNight: CGSize(width: 188, height: 18)
        case .gardenStepMedium: CGSize(width: 212, height: 18)
        case .gardenStepMediumNight: CGSize(width: 212, height: 18)
        case .gardenStepLarge: CGSize(width: 252, height: 18)
        case .gardenStepLargeNight: CGSize(width: 252, height: 18)
        case .gardenShelf: CGSize(width: 256, height: 10)
        case .gardenShelfNight: CGSize(width: 256, height: 10)
        case .gardenPetals1: CGSize(width: 72, height: 96)
        case .gardenPetals2: CGSize(width: 72, height: 96)
        case .gardenPetals3: CGSize(width: 72, height: 96)
        case .gardenPetals4: CGSize(width: 72, height: 96)
        case .gardenPetals5: CGSize(width: 72, height: 96)
        case .gardenPetals6: CGSize(width: 72, height: 96)
        case .gardenBird1: CGSize(width: 22, height: 18)
        case .gardenBird2: CGSize(width: 22, height: 18)
        case .gardenBird3: CGSize(width: 22, height: 18)
        case .gardenShade: CGSize(width: 8, height: 9)
        case .gardenBoard: CGSize(width: 256, height: 17)
        case .gardenCounter: CGSize(width: 64, height: 80)
        case .gardenAwning: CGSize(width: 24, height: 23)
        case .gardenStand: CGSize(width: 98, height: 26)
        case .gardenSide: CGSize(width: 126, height: 256)
        case .gardenLamp: CGSize(width: 14, height: 20)
        case .gardenSpring: CGSize(width: 152, height: 89)
        case .gardenChime: CGSize(width: 17, height: 36)
        case .gardenFan: CGSize(width: 42, height: 25)
        case .gardenWisher: CGSize(width: 27, height: 28)
        case .gardenTeapot: CGSize(width: 35, height: 31)
        case .gardenCrane: CGSize(width: 39, height: 28)
        case .gardenDango: CGSize(width: 35, height: 19)
        case .gardenDoll: CGSize(width: 17, height: 34)
        case .gardenUmbrella: CGSize(width: 44, height: 31)
        case .gardenDrum: CGSize(width: 33, height: 32)
        case .gardenMask: CGSize(width: 25, height: 30)
        case .gardenKoi: CGSize(width: 38, height: 19)
        case .gardenBento: CGSize(width: 36, height: 20)
        case .keepWindowDay: CGSize(width: 58, height: 92)
        case .keepUnderDay: CGSize(width: 256, height: 256)
        case .keepEdgeDay: CGSize(width: 256, height: 32)
        case .keepWindowDusk: CGSize(width: 58, height: 92)
        case .keepUnderDusk: CGSize(width: 256, height: 256)
        case .keepEdgeDusk: CGSize(width: 256, height: 32)
        case .keepWindowNight: CGSize(width: 58, height: 92)
        case .keepUnderNight: CGSize(width: 256, height: 256)
        case .keepEdgeNight: CGSize(width: 256, height: 32)
        case .keepWallDay: CGSize(width: 256, height: 128)
        case .keepWallDusk: CGSize(width: 256, height: 128)
        case .keepWallNight: CGSize(width: 256, height: 128)
        case .keepPlinthDay: CGSize(width: 256, height: 18)
        case .keepPlinthDusk: CGSize(width: 256, height: 18)
        case .keepPlinthNight: CGSize(width: 256, height: 18)
        case .keepFlagsDay: CGSize(width: 256, height: 64)
        case .keepFlagsDusk: CGSize(width: 256, height: 64)
        case .keepFlagsNight: CGSize(width: 256, height: 64)
        case .keepPillarDay: CGSize(width: 34, height: 32)
        case .keepPillarDusk: CGSize(width: 34, height: 32)
        case .keepPillarNight: CGSize(width: 34, height: 32)
        case .keepPillarFootDay: CGSize(width: 46, height: 22)
        case .keepPillarFootDusk: CGSize(width: 46, height: 22)
        case .keepPillarFootNight: CGSize(width: 46, height: 22)
        case .keepBannerRedDay: CGSize(width: 48, height: 90)
        case .keepBannerRedDusk: CGSize(width: 48, height: 90)
        case .keepBannerRedNight: CGSize(width: 48, height: 90)
        case .keepBannerBlueDay: CGSize(width: 48, height: 90)
        case .keepBannerBlueDusk: CGSize(width: 48, height: 90)
        case .keepBannerBlueNight: CGSize(width: 48, height: 90)
        case .keepBracket: CGSize(width: 18, height: 30)
        case .keepBracketNight: CGSize(width: 18, height: 30)
        case .keepArmour: CGSize(width: 50, height: 94)
        case .keepArmourNight: CGSize(width: 50, height: 94)
        case .keepCell: CGSize(width: 80, height: 94)
        case .keepCellNight: CGSize(width: 80, height: 94)
        case .keepCoffer: CGSize(width: 52, height: 38)
        case .keepCofferNight: CGSize(width: 52, height: 38)
        case .keepCofferOpen: CGSize(width: 52, height: 39)
        case .keepCofferOpenNight: CGSize(width: 52, height: 39)
        case .keepBarrels: CGSize(width: 60, height: 58)
        case .keepBarrelsNight: CGSize(width: 60, height: 58)
        case .keepCandles: CGSize(width: 26, height: 62)
        case .keepCandlesNight: CGSize(width: 26, height: 62)
        case .keepDaisSmall: CGSize(width: 188, height: 18)
        case .keepDaisSmallNight: CGSize(width: 188, height: 18)
        case .keepDaisMedium: CGSize(width: 212, height: 18)
        case .keepDaisMediumNight: CGSize(width: 212, height: 18)
        case .keepDaisLarge: CGSize(width: 252, height: 18)
        case .keepDaisLargeNight: CGSize(width: 252, height: 18)
        case .keepShelf: CGSize(width: 256, height: 10)
        case .keepShelfNight: CGSize(width: 256, height: 10)
        case .keepFire1: CGSize(width: 14, height: 24)
        case .keepFire2: CGSize(width: 14, height: 24)
        case .keepFire3: CGSize(width: 14, height: 24)
        case .keepFire4: CGSize(width: 14, height: 24)
        case .keepStare1: CGSize(width: 11, height: 3)
        case .keepBat1: CGSize(width: 34, height: 18)
        case .keepStare2: CGSize(width: 11, height: 3)
        case .keepBat2: CGSize(width: 34, height: 18)
        case .keepShade: CGSize(width: 8, height: 9)
        case .keepBoard: CGSize(width: 256, height: 17)
        case .keepCounter: CGSize(width: 64, height: 80)
        case .keepAwning: CGSize(width: 24, height: 23)
        case .keepAltar: CGSize(width: 98, height: 26)
        case .keepSide: CGSize(width: 126, height: 256)
        case .keepLamp: CGSize(width: 11, height: 20)
        case .keepBoss: CGSize(width: 145, height: 105)
        case .keepPotionRed: CGSize(width: 19, height: 30)
        case .keepPotionBlue: CGSize(width: 19, height: 35)
        case .keepPotionGreen: CGSize(width: 19, height: 32)
        case .keepCrown: CGSize(width: 29, height: 22)
        case .keepTome: CGSize(width: 28, height: 32)
        case .keepSkull: CGSize(width: 25, height: 32)
        case .keepSword: CGSize(width: 29, height: 42)
        case .keepShield: CGSize(width: 27, height: 33)
        case .keepSwords: CGSize(width: 33, height: 29)
        case .keepEgg: CGSize(width: 28, height: 32)
        case .keepScroll: CGSize(width: 33, height: 25)
        case .keepOrb: CGSize(width: 27, height: 34)
        case .keepDie: CGSize(width: 26, height: 29)
        case .keepKeys: CGSize(width: 20, height: 33)
        case .keepHam: CGSize(width: 37, height: 25)
        case .workWindowDay: CGSize(width: 62, height: 64)
        case .workUnderDay: CGSize(width: 128, height: 128)
        case .workEdgeDay: CGSize(width: 256, height: 32)
        case .workWindowDusk: CGSize(width: 62, height: 64)
        case .workUnderDusk: CGSize(width: 128, height: 128)
        case .workEdgeDusk: CGSize(width: 256, height: 32)
        case .workWindowNight: CGSize(width: 62, height: 64)
        case .workUnderNight: CGSize(width: 128, height: 128)
        case .workEdgeNight: CGSize(width: 256, height: 32)
        case .workWallDay: CGSize(width: 64, height: 64)
        case .workWallDusk: CGSize(width: 64, height: 64)
        case .workWallNight: CGSize(width: 64, height: 64)
        case .workFootDay: CGSize(width: 64, height: 34)
        case .workFootDusk: CGSize(width: 64, height: 34)
        case .workFootNight: CGSize(width: 64, height: 34)
        case .workFloorDay: CGSize(width: 256, height: 64)
        case .workFloorDusk: CGSize(width: 256, height: 64)
        case .workFloorNight: CGSize(width: 256, height: 64)
        case .workGarland: CGSize(width: 64, height: 24)
        case .workGarlandNight: CGSize(width: 64, height: 24)
        case .workTree: CGSize(width: 95, height: 170)
        case .workTreeNight: CGSize(width: 95, height: 170)
        case .workTreeSmall: CGSize(width: 75, height: 138)
        case .workTreeSmallNight: CGSize(width: 75, height: 138)
        case .workCane: CGSize(width: 16, height: 24)
        case .workCaneNight: CGSize(width: 16, height: 24)
        case .workCaneFoot: CGSize(width: 24, height: 12)
        case .workCaneFootNight: CGSize(width: 24, height: 12)
        case .workBelt: CGSize(width: 32, height: 14)
        case .workBeltNight: CGSize(width: 32, height: 14)
        case .workTunnel: CGSize(width: 36, height: 58)
        case .workTunnelNight: CGSize(width: 36, height: 58)
        case .workMachine: CGSize(width: 90, height: 91)
        case .workMachineNight: CGSize(width: 90, height: 91)
        case .workSoldier: CGSize(width: 42, height: 94)
        case .workSoldierNight: CGSize(width: 42, height: 94)
        case .workHorse: CGSize(width: 60, height: 61)
        case .workHorseNight: CGSize(width: 60, height: 61)
        case .workSack: CGSize(width: 64, height: 74)
        case .workSackNight: CGSize(width: 64, height: 74)
        case .workBench: CGSize(width: 100, height: 65)
        case .workBenchNight: CGSize(width: 100, height: 65)
        case .workPegs: CGSize(width: 82, height: 52)
        case .workPegsNight: CGSize(width: 82, height: 52)
        case .workCalendar: CGSize(width: 34, height: 40)
        case .workCalendarNight: CGSize(width: 34, height: 40)
        case .workWreath: CGSize(width: 50, height: 53)
        case .workWreathNight: CGSize(width: 50, height: 53)
        case .workSleighSmall: CGSize(width: 190, height: 32)
        case .workSleighSmallNight: CGSize(width: 190, height: 32)
        case .workSleighMedium: CGSize(width: 214, height: 32)
        case .workSleighMediumNight: CGSize(width: 214, height: 32)
        case .workSleighLarge: CGSize(width: 254, height: 32)
        case .workSleighLargeNight: CGSize(width: 254, height: 32)
        case .workShelf: CGSize(width: 256, height: 10)
        case .workShelfNight: CGSize(width: 256, height: 10)
        case .workLights1: CGSize(width: 95, height: 170)
        case .workLightsSmall1: CGSize(width: 75, height: 138)
        case .workLights2: CGSize(width: 95, height: 170)
        case .workLightsSmall2: CGSize(width: 75, height: 138)
        case .workParade: CGSize(width: 96, height: 32)
        case .workReindeer: CGSize(width: 157, height: 105)
        case .workShade: CGSize(width: 8, height: 9)
        case .workBoard: CGSize(width: 256, height: 17)
        case .workCounter: CGSize(width: 64, height: 80)
        case .workAwning: CGSize(width: 24, height: 23)
        case .workPresent: CGSize(width: 98, height: 26)
        case .workSide: CGSize(width: 126, height: 256)
        case .workLamp: CGSize(width: 13, height: 22)
        case .workGingerbread: CGSize(width: 29, height: 35)
        case .workTeddy: CGSize(width: 33, height: 37)
        case .workDrum: CGSize(width: 31, height: 33)
        case .workEngine: CGSize(width: 40, height: 31)
        case .workCookies: CGSize(width: 40, height: 25)
        case .workBauble: CGSize(width: 25, height: 34)
        case .workBaubleBlue: CGSize(width: 25, height: 34)
        case .workBell: CGSize(width: 29, height: 35)
        case .workStocking: CGSize(width: 25, height: 36)
        case .workPoinsettia: CGSize(width: 29, height: 34)
        case .workSweets: CGSize(width: 28, height: 37)
        case .workLetter: CGSize(width: 34, height: 26)
        case .workGiftRed: CGSize(width: 24, height: 27)
        case .workGiftBlue: CGSize(width: 21, height: 31)
        case .workGiftGreen: CGSize(width: 30, height: 22)
        case .towerFaceDay: CGSize(width: 217, height: 217)
        case .towerFaceLargeDay: CGSize(width: 269, height: 269)
        case .towerUnderDay: CGSize(width: 128, height: 128)
        case .towerEdgeDay: CGSize(width: 256, height: 32)
        case .towerFaceDusk: CGSize(width: 217, height: 217)
        case .towerFaceLargeDusk: CGSize(width: 269, height: 269)
        case .towerUnderDusk: CGSize(width: 128, height: 128)
        case .towerEdgeDusk: CGSize(width: 256, height: 32)
        case .towerFaceNight: CGSize(width: 217, height: 217)
        case .towerFaceLargeNight: CGSize(width: 269, height: 269)
        case .towerUnderNight: CGSize(width: 128, height: 128)
        case .towerEdgeNight: CGSize(width: 256, height: 32)
        case .towerWallDay: CGSize(width: 48, height: 48)
        case .towerWallDusk: CGSize(width: 48, height: 48)
        case .towerWallNight: CGSize(width: 48, height: 48)
        case .towerFootDay: CGSize(width: 64, height: 30)
        case .towerFootDusk: CGSize(width: 64, height: 30)
        case .towerFootNight: CGSize(width: 64, height: 30)
        case .towerFloorDay: CGSize(width: 256, height: 64)
        case .towerFloorDusk: CGSize(width: 256, height: 64)
        case .towerFloorNight: CGSize(width: 256, height: 64)
        case .towerMirror: CGSize(width: 42, height: 66)
        case .towerMirrorNight: CGSize(width: 42, height: 66)
        case .towerBalloons: CGSize(width: 58, height: 97)
        case .towerBalloonsNight: CGSize(width: 58, height: 97)
        case .towerTable: CGSize(width: 110, height: 62)
        case .towerTableNight: CGSize(width: 110, height: 62)
        case .towerGramophone: CGSize(width: 65, height: 75)
        case .towerGramophoneNight: CGSize(width: 65, height: 75)
        case .towerBell: CGSize(width: 72, height: 80)
        case .towerBellNight: CGSize(width: 72, height: 80)
        case .towerStageSmall: CGSize(width: 188, height: 26)
        case .towerStageSmallNight: CGSize(width: 188, height: 26)
        case .towerStageMedium: CGSize(width: 212, height: 26)
        case .towerStageMediumNight: CGSize(width: 212, height: 26)
        case .towerStageLarge: CGSize(width: 252, height: 26)
        case .towerStageLargeNight: CGSize(width: 252, height: 26)
        case .towerShelf: CGSize(width: 256, height: 10)
        case .towerShelfNight: CGSize(width: 256, height: 10)
        case .towerWheel1: CGSize(width: 51, height: 51)
        case .towerWheel2: CGSize(width: 51, height: 51)
        case .towerWheel3: CGSize(width: 51, height: 51)
        case .towerWheel4: CGSize(width: 51, height: 51)
        case .towerBigWheel1: CGSize(width: 75, height: 75)
        case .towerBigWheel2: CGSize(width: 75, height: 75)
        case .towerBigWheel3: CGSize(width: 75, height: 75)
        case .towerBigWheel4: CGSize(width: 75, height: 75)
        case .towerBigWheel5: CGSize(width: 75, height: 75)
        case .towerBigWheel6: CGSize(width: 75, height: 75)
        case .towerPendulum1: CGSize(width: 80, height: 112)
        case .towerFireGold1: CGSize(width: 47, height: 47)
        case .towerFireRose1: CGSize(width: 47, height: 47)
        case .towerFireMint1: CGSize(width: 47, height: 47)
        case .towerPendulum2: CGSize(width: 80, height: 112)
        case .towerFireGold2: CGSize(width: 47, height: 47)
        case .towerFireRose2: CGSize(width: 47, height: 47)
        case .towerFireMint2: CGSize(width: 47, height: 47)
        case .towerPendulum3: CGSize(width: 80, height: 112)
        case .towerFireGold3: CGSize(width: 47, height: 47)
        case .towerFireRose3: CGSize(width: 47, height: 47)
        case .towerFireMint3: CGSize(width: 47, height: 47)
        case .towerPendulum4: CGSize(width: 80, height: 112)
        case .towerFireGold4: CGSize(width: 47, height: 47)
        case .towerFireRose4: CGSize(width: 47, height: 47)
        case .towerFireMint4: CGSize(width: 47, height: 47)
        case .towerPendulum5: CGSize(width: 80, height: 112)
        case .towerFireGold5: CGSize(width: 47, height: 47)
        case .towerFireRose5: CGSize(width: 47, height: 47)
        case .towerFireMint5: CGSize(width: 47, height: 47)
        case .towerShine1: CGSize(width: 42, height: 38)
        case .towerShine2: CGSize(width: 42, height: 38)
        case .towerShine3: CGSize(width: 42, height: 38)
        case .towerShade: CGSize(width: 8, height: 9)
        case .towerCuckoo: CGSize(width: 145, height: 108)
        case .towerLamp: CGSize(width: 17, height: 24)
        case .towerSide: CGSize(width: 126, height: 256)
        case .towerBoard: CGSize(width: 256, height: 17)
        case .towerCounter: CGSize(width: 64, height: 80)
        case .towerAwning: CGSize(width: 24, height: 23)
        case .towerBox: CGSize(width: 98, height: 26)
        case .towerGrapes: CGSize(width: 34, height: 35)
        case .towerHatCoral: CGSize(width: 28, height: 36)
        case .towerHatBlue: CGSize(width: 28, height: 36)
        case .towerBlower: CGSize(width: 43, height: 16)
        case .towerMask: CGSize(width: 42, height: 34)
        case .towerHourglass: CGSize(width: 22, height: 37)
        case .towerAlarm: CGSize(width: 29, height: 37)
        case .towerPocket: CGSize(width: 27, height: 38)
        case .towerBall: CGSize(width: 37, height: 40)
        case .towerFirstDay: CGSize(width: 30, height: 35)
        case .towerRattle: CGSize(width: 32, height: 35)
        case .towerCog: CGSize(width: 33, height: 35)
        case .towerSparklers: CGSize(width: 27, height: 39)
        case .towerTopHat: CGSize(width: 37, height: 26)
        case .loveUnderDay: CGSize(width: 64, height: 64)
        case .loveEdgeDay: CGSize(width: 256, height: 32)
        case .loveUnderDusk: CGSize(width: 64, height: 64)
        case .loveEdgeDusk: CGSize(width: 256, height: 32)
        case .loveUnderNight: CGSize(width: 64, height: 64)
        case .loveEdgeNight: CGSize(width: 256, height: 32)
        case .loveHedgeDay: CGSize(width: 128, height: 96)
        case .loveHedgeDusk: CGSize(width: 128, height: 96)
        case .loveHedgeNight: CGSize(width: 128, height: 96)
        case .loveHedgeTopDay: CGSize(width: 128, height: 16)
        case .loveHedgeTopDusk: CGSize(width: 128, height: 16)
        case .loveHedgeTopNight: CGSize(width: 128, height: 16)
        case .loveWaterDay: CGSize(width: 128, height: 28)
        case .loveWaterDusk: CGSize(width: 128, height: 28)
        case .loveWaterNight: CGSize(width: 128, height: 28)
        case .lovePierDay: CGSize(width: 256, height: 64)
        case .lovePierDusk: CGSize(width: 256, height: 64)
        case .lovePierNight: CGSize(width: 256, height: 64)
        case .loveFarDay: CGSize(width: 256, height: 74)
        case .loveFarDusk: CGSize(width: 256, height: 74)
        case .loveFarNight: CGSize(width: 256, height: 74)
        case .loveTunnel: CGSize(width: 190, height: 170)
        case .loveTunnelNight: CGSize(width: 190, height: 170)
        case .loveTunnelLarge: CGSize(width: 238, height: 212)
        case .loveTunnelLargeNight: CGSize(width: 238, height: 212)
        case .loveSwan: CGSize(width: 86, height: 67)
        case .loveSwanNight: CGSize(width: 86, height: 67)
        case .loveBalloon: CGSize(width: 49, height: 74)
        case .loveBalloonNight: CGSize(width: 49, height: 74)
        case .lovePost: CGSize(width: 36, height: 92)
        case .lovePostNight: CGSize(width: 36, height: 92)
        case .loveBench: CGSize(width: 74, height: 44)
        case .loveBenchNight: CGSize(width: 74, height: 44)
        case .loveBarrow: CGSize(width: 75, height: 56)
        case .loveBarrowNight: CGSize(width: 75, height: 56)
        case .loveMailbox: CGSize(width: 33, height: 60)
        case .loveMailboxNight: CGSize(width: 33, height: 60)
        case .loveStageSmall: CGSize(width: 188, height: 26)
        case .loveStageSmallNight: CGSize(width: 188, height: 26)
        case .loveStageMedium: CGSize(width: 212, height: 26)
        case .loveStageMediumNight: CGSize(width: 212, height: 26)
        case .loveStageLarge: CGSize(width: 252, height: 26)
        case .loveStageLargeNight: CGSize(width: 252, height: 26)
        case .loveShelf: CGSize(width: 256, height: 10)
        case .loveShelfNight: CGSize(width: 256, height: 10)
        case .loveBulbs1: CGSize(width: 190, height: 170)
        case .loveBulbsLarge1: CGSize(width: 238, height: 212)
        case .loveBulbs2: CGSize(width: 190, height: 170)
        case .loveBulbsLarge2: CGSize(width: 238, height: 212)
        case .loveHearts1: CGSize(width: 46, height: 54)
        case .loveHearts2: CGSize(width: 46, height: 54)
        case .loveHearts3: CGSize(width: 46, height: 54)
        case .loveHearts4: CGSize(width: 46, height: 54)
        case .loveHearts5: CGSize(width: 46, height: 54)
        case .loveShade: CGSize(width: 8, height: 9)
        case .loveCats: CGSize(width: 139, height: 94)
        case .loveLamp: CGSize(width: 17, height: 24)
        case .loveGarland: CGSize(width: 38, height: 22)
        case .loveSide: CGSize(width: 126, height: 256)
        case .loveBoard: CGSize(width: 256, height: 17)
        case .loveCounter: CGSize(width: 64, height: 80)
        case .loveAwning: CGSize(width: 24, height: 23)
        case .loveBox: CGSize(width: 98, height: 26)
        case .loveBonbons: CGSize(width: 43, height: 36)
        case .loveVase: CGSize(width: 27, height: 41)
        case .loveLetter: CGSize(width: 37, height: 25)
        case .loveLolly: CGSize(width: 27, height: 42)
        case .loveCupcake: CGSize(width: 31, height: 36)
        case .loveKite: CGSize(width: 27, height: 44)
        case .loveMixtape: CGSize(width: 38, height: 27)
        case .lovePerfume: CGSize(width: 29, height: 34)
        case .loveRing: CGSize(width: 29, height: 27)
        case .loveBow: CGSize(width: 43, height: 32)
        case .loveMugs: CGSize(width: 45, height: 28)
        case .lovePhotos: CGSize(width: 21, height: 42)
        case .lovePadlock: CGSize(width: 27, height: 34)
        case .loveBerry: CGSize(width: 25, height: 32)
        case .spookUnderDay: CGSize(width: 256, height: 256)
        case .spookEdgeDay: CGSize(width: 256, height: 32)
        case .spookUnderDusk: CGSize(width: 256, height: 256)
        case .spookEdgeDusk: CGSize(width: 256, height: 32)
        case .spookUnderNight: CGSize(width: 256, height: 256)
        case .spookEdgeNight: CGSize(width: 256, height: 32)
        case .spookFieldDay: CGSize(width: 256, height: 64)
        case .spookFieldDusk: CGSize(width: 256, height: 64)
        case .spookFieldNight: CGSize(width: 256, height: 64)
        case .spookFenceDay: CGSize(width: 256, height: 44)
        case .spookFenceDusk: CGSize(width: 256, height: 44)
        case .spookFenceNight: CGSize(width: 256, height: 44)
        case .spookHouseDay: CGSize(width: 128, height: 128)
        case .spookHouseDusk: CGSize(width: 128, height: 128)
        case .spookHouseNight: CGSize(width: 128, height: 128)
        case .spookHillsDay: CGSize(width: 256, height: 128)
        case .spookHillsDusk: CGSize(width: 256, height: 128)
        case .spookHillsNight: CGSize(width: 256, height: 128)
        case .spookTree: CGSize(width: 108, height: 140)
        case .spookTreeNight: CGSize(width: 108, height: 140)
        case .spookHeap: CGSize(width: 98, height: 46)
        case .spookHeapNight: CGSize(width: 98, height: 46)
        case .spookScarecrow: CGSize(width: 67, height: 88)
        case .spookScarecrowNight: CGSize(width: 67, height: 88)
        case .spookCauldron: CGSize(width: 55, height: 58)
        case .spookCauldronNight: CGSize(width: 55, height: 58)
        case .spookStones: CGSize(width: 86, height: 38)
        case .spookStonesNight: CGSize(width: 86, height: 38)
        case .spookLantern: CGSize(width: 39, height: 36)
        case .spookLanternNight: CGSize(width: 39, height: 36)
        case .spookBalesSmall: CGSize(width: 188, height: 26)
        case .spookBalesSmallNight: CGSize(width: 188, height: 26)
        case .spookBalesMedium: CGSize(width: 212, height: 26)
        case .spookBalesMediumNight: CGSize(width: 212, height: 26)
        case .spookBalesLarge: CGSize(width: 252, height: 26)
        case .spookBalesLargeNight: CGSize(width: 252, height: 26)
        case .spookShelf: CGSize(width: 256, height: 10)
        case .spookShelfNight: CGSize(width: 256, height: 10)
        case .spookMoon: CGSize(width: 150, height: 150)
        case .spookGhost1: CGSize(width: 46, height: 52)
        case .spookGhost2: CGSize(width: 46, height: 52)
        case .spookGhost3: CGSize(width: 46, height: 52)
        case .spookGhost4: CGSize(width: 46, height: 52)
        case .spookBat1: CGSize(width: 30, height: 18)
        case .spookBat2: CGSize(width: 30, height: 18)
        case .spookHeapGlint: CGSize(width: 98, height: 46)
        case .spookLanternGlint: CGSize(width: 39, height: 36)
        case .spookShade: CGSize(width: 8, height: 9)
        case .spookDen: CGSize(width: 144, height: 80)
        case .spookLamp: CGSize(width: 17, height: 24)
        case .spookWeb: CGSize(width: 36, height: 34)
        case .spookGarland: CGSize(width: 38, height: 24)
        case .spookSide: CGSize(width: 126, height: 256)
        case .spookBoard: CGSize(width: 256, height: 17)
        case .spookCounter: CGSize(width: 64, height: 80)
        case .spookAwning: CGSize(width: 24, height: 23)
        case .spookCrate: CGSize(width: 98, height: 26)
        case .spookCandies: CGSize(width: 31, height: 35)
        case .spookWitchHat: CGSize(width: 43, height: 35)
        case .spookBroom: CGSize(width: 20, height: 44)
        case .spookCandles: CGSize(width: 34, height: 34)
        case .spookSpider: CGSize(width: 36, height: 40)
        case .spookPotion: CGSize(width: 23, height: 35)
        case .spookPotionPink: CGSize(width: 23, height: 35)
        case .spookSkull: CGSize(width: 29, height: 31)
        case .spookCat: CGSize(width: 32, height: 38)
        case .spookLolly: CGSize(width: 27, height: 42)
        case .spookBook: CGSize(width: 36, height: 28)
        case .spookOwl: CGSize(width: 27, height: 37)
        case .spookJack: CGSize(width: 31, height: 30)
        case .grottoWall: CGSize(width: 256, height: 128)
        case .grottoChamber: CGSize(width: 216, height: 150)
        case .grottoRoofFar: CGSize(width: 256, height: 84)
        case .grottoRoof: CGSize(width: 256, height: 104)
        case .grottoLake: CGSize(width: 256, height: 180)
        case .grottoGiants: CGSize(width: 120, height: 146)
        case .grottoCluster: CGSize(width: 76, height: 70)
        case .grottoSprig: CGSize(width: 40, height: 34)
        case .grottoShore: CGSize(width: 256, height: 96)
        case .royalMoon: CGSize(width: 66, height: 66)
        case .royalCastle: CGSize(width: 196, height: 200)
        case .royalPeaks: CGSize(width: 256, height: 110)
        case .royalLake: CGSize(width: 256, height: 90)
        case .royalPines: CGSize(width: 256, height: 64)
        case .royalTerrace: CGSize(width: 256, height: 240)
        case .royalLamp: CGSize(width: 24, height: 60)
        case .royalFountain: CGSize(width: 104, height: 76)
        case .lavaPeaks: CGSize(width: 256, height: 100)
        case .lavaVolcano: CGSize(width: 210, height: 130)
        case .lavaSmoke: CGSize(width: 110, height: 84)
        case .lavaFort: CGSize(width: 176, height: 190)
        case .lavaRiver: CGSize(width: 256, height: 120)
        case .lavaBasalt: CGSize(width: 256, height: 120)
        case .ruinWoodFar: CGSize(width: 256, height: 200)
        case .ruinWood: CGSize(width: 256, height: 220)
        case .ruinCanopy: CGSize(width: 256, height: 118)
        case .ruinGate: CGSize(width: 150, height: 156)
        case .ruinPillar: CGSize(width: 44, height: 124)
        case .ruinFloor: CGSize(width: 256, height: 240)
        case .ruinTree: CGSize(width: 108, height: 300)
        case .isleBig: CGSize(width: 214, height: 206)
        case .isleMedium: CGSize(width: 110, height: 92)
        case .isleSmall: CGSize(width: 62, height: 54)
        case .isleBridge: CGSize(width: 96, height: 34)
        case .isleCloudsFar: CGSize(width: 256, height: 120)
        case .isleClouds: CGSize(width: 256, height: 230)
        case .shroomHouse: CGSize(width: 148, height: 150)
        case .shroomCottage: CGSize(width: 96, height: 96)
        case .shroomHut: CGSize(width: 70, height: 70)
        case .shroomHills: CGSize(width: 256, height: 130)
        case .shroomLawn: CGSize(width: 256, height: 240)
        case .shroomPath: CGSize(width: 120, height: 150)
        case .shroomLamp: CGSize(width: 30, height: 56)
        case .shroomGarland: CGSize(width: 128, height: 26)
        case .polarAurora: CGSize(width: 256, height: 190)
        case .polarPeaks: CGSize(width: 256, height: 118)
        case .polarLake: CGSize(width: 256, height: 70)
        case .polarPine: CGSize(width: 57, height: 92)
        case .polarPineSmall: CGSize(width: 35, height: 58)
        case .polarIgloo: CGSize(width: 108, height: 58)
        case .polarPenguins: CGSize(width: 52, height: 30)
        case .polarSnow: CGSize(width: 256, height: 240)
        case .duneSun: CGSize(width: 110, height: 110)
        case .dunePyramids: CGSize(width: 256, height: 74)
        case .duneTemple: CGSize(width: 220, height: 160)
        case .duneSand: CGSize(width: 256, height: 260)
        case .duneOasis: CGSize(width: 170, height: 44)
        case .duneCat: CGSize(width: 52, height: 78)
        case .shrineTemple: CGSize(width: 200, height: 214)
        case .shrineIsle: CGSize(width: 84, height: 96)
        case .shrineIsleSmall: CGSize(width: 84, height: 96)
        case .shrineBeam: CGSize(width: 48, height: 256)
        case .shrineCloudsFar: CGSize(width: 256, height: 130)
        case .shrineClouds: CGSize(width: 256, height: 230)
        case .sunkenCity: CGSize(width: 236, height: 176)
        case .sunkenFar: CGSize(width: 256, height: 120)
        case .sunkenRays: CGSize(width: 256, height: 220)
        case .sunkenFloor: CGSize(width: 256, height: 240)
        case .sunkenColumn: CGSize(width: 92, height: 38)
        case .balloonNote: CGSize(width: 15, height: 16)
        case .balloonHeart: CGSize(width: 15, height: 16)
        case .balloonAlert: CGSize(width: 15, height: 16)
        case .balloonAsk: CGSize(width: 15, height: 16)
        case .balloonSleep: CGSize(width: 15, height: 16)
        case .balloonDots: CGSize(width: 15, height: 16)
        case .balloonStar: CGSize(width: 15, height: 16)
        case .deck: CGSize(width: 46, height: 24)
        case .deckOn: CGSize(width: 46, height: 24)
        case .deckPress: CGSize(width: 46, height: 24)
        case .spark: CGSize(width: 15, height: 15)
        case .sparkWide: CGSize(width: 15, height: 15)
        case .sparkOut: CGSize(width: 15, height: 15)
        case .snow1: CGSize(width: 200, height: 150)
        case .snow2: CGSize(width: 200, height: 150)
        case .snow3: CGSize(width: 200, height: 150)
        case .snow4: CGSize(width: 200, height: 150)
        case .tear1: CGSize(width: 200, height: 150)
        case .tear2: CGSize(width: 200, height: 150)
        case .tear3: CGSize(width: 200, height: 150)
        case .outfitClassic: CGSize(width: 448, height: 280)
        case .outfitBedroom: CGSize(width: 448, height: 280)
        case .outfitArcade: CGSize(width: 448, height: 280)
        case .outfitBeach: CGSize(width: 448, height: 280)
        case .outfitCabin: CGSize(width: 448, height: 280)
        case .outfitCamp: CGSize(width: 448, height: 280)
        case .outfitRooftop: CGSize(width: 448, height: 280)
        case .outfitSpaceship: CGSize(width: 448, height: 280)
        case .outfitSeabed: CGSize(width: 448, height: 280)
        case .outfitGarden: CGSize(width: 448, height: 280)
        case .outfitCastle: CGSize(width: 448, height: 280)
        case .outfitChristmas: CGSize(width: 448, height: 280)
        case .outfitNewYear: CGSize(width: 448, height: 280)
        case .outfitValentine: CGSize(width: 448, height: 280)
        case .outfitHalloween: CGSize(width: 448, height: 280)
        case .iconSearch: CGSize(width: 11, height: 11)
        case .iconPlus: CGSize(width: 11, height: 11)
        case .iconGear: CGSize(width: 11, height: 11)
        case .iconMore: CGSize(width: 11, height: 9)
        case .iconBack: CGSize(width: 11, height: 9)
        case .iconPad: CGSize(width: 11, height: 9)
        case .iconScreen: CGSize(width: 11, height: 9)
        case .iconFast: CGSize(width: 11, height: 9)
        case .iconBrush: CGSize(width: 11, height: 10)
        case .iconGlobe: CGSize(width: 11, height: 9)
        case .iconCloud: CGSize(width: 11, height: 7)
        case .iconSave: CGSize(width: 11, height: 9)
        case .iconBox: CGSize(width: 11, height: 8)
        case .iconInfo: CGSize(width: 11, height: 9)
        case .iconCamera: CGSize(width: 11, height: 8)
        case .iconMagnifier: CGSize(width: 11, height: 10)
        case .iconExit: CGSize(width: 11, height: 9)
        case .iconStar: CGSize(width: 9, height: 9)
        case .iconHeart: CGSize(width: 9, height: 8)
        case .iconTrophy: CGSize(width: 9, height: 8)
        case .iconClock: CGSize(width: 9, height: 8)
        case .iconEgg: CGSize(width: 9, height: 9)
        case .iconHouse: CGSize(width: 9, height: 8)
        case .iconFlag: CGSize(width: 9, height: 8)
        case .iconGrid: CGSize(width: 9, height: 9)
        case .iconRun: CGSize(width: 11, height: 8)
        case .iconBag: CGSize(width: 9, height: 10)
        case .iconPin: CGSize(width: 7, height: 10)
        case .iconKeys: CGSize(width: 11, height: 7)
        case .iconCross: CGSize(width: 11, height: 9)
        case .iconPause: CGSize(width: 8, height: 9)
        case .iconUp: CGSize(width: 9, height: 8)
        case .iconDown: CGSize(width: 9, height: 8)
        case .iconRight: CGSize(width: 9, height: 9)
        case .iconLeft: CGSize(width: 9, height: 9)
        }
    }
}

/// How the hero and the critter are. Each posture has its drawing in the sheet
/// of every outfit, always in the same place.
enum FGPosture: String, CaseIterable {
    case heroSit
    case heroSitLow
    case heroSitLeft
    case heroSitFarLeft
    case heroSitRight
    case heroSitFarRight
    case heroTapLeft
    case heroTapRight
    case heroSlump
    case heroTurn
    case heroTurnLow
    case heroCheer
    case heroCheerUp
    case heroScratch
    case heroScratchIn
    case heroHold
    case heroStand
    case heroReach
    case heroPush
    case heroPortrait
    case moss
    case mossBlink
    case mossSquash
    case mossTall
    case mossRight
    case mossUp
    case mossLeafLeft
    case mossLeafRight
    case mossGlad
    case mossGladUp
    case mossWow
    case mossSleep
    case mossSleepLow
    case mossBack
    case mossBackLow

    /// Where it is in a sheet, in drawing pixels.
    var cell: CGRect {
        switch self {
        case .heroSit: CGRect(x: 0, y: 0, width: 56, height: 64)
        case .heroSitLow: CGRect(x: 56, y: 0, width: 56, height: 64)
        case .heroSitLeft: CGRect(x: 112, y: 0, width: 56, height: 64)
        case .heroSitFarLeft: CGRect(x: 168, y: 0, width: 56, height: 64)
        case .heroSitRight: CGRect(x: 224, y: 0, width: 56, height: 64)
        case .heroSitFarRight: CGRect(x: 280, y: 0, width: 56, height: 64)
        case .heroTapLeft: CGRect(x: 336, y: 0, width: 56, height: 64)
        case .heroTapRight: CGRect(x: 392, y: 0, width: 56, height: 64)
        case .heroSlump: CGRect(x: 0, y: 64, width: 56, height: 64)
        case .heroTurn: CGRect(x: 56, y: 64, width: 56, height: 64)
        case .heroTurnLow: CGRect(x: 112, y: 64, width: 56, height: 64)
        case .heroCheer: CGRect(x: 168, y: 64, width: 56, height: 64)
        case .heroCheerUp: CGRect(x: 224, y: 64, width: 56, height: 64)
        case .heroScratch: CGRect(x: 280, y: 64, width: 56, height: 64)
        case .heroScratchIn: CGRect(x: 336, y: 64, width: 56, height: 64)
        case .heroHold: CGRect(x: 392, y: 64, width: 56, height: 64)
        case .heroStand: CGRect(x: 0, y: 128, width: 56, height: 64)
        case .heroReach: CGRect(x: 56, y: 128, width: 56, height: 64)
        case .heroPush: CGRect(x: 112, y: 128, width: 56, height: 64)
        case .heroPortrait: CGRect(x: 168, y: 128, width: 38, height: 38)
        case .moss: CGRect(x: 0, y: 192, width: 44, height: 44)
        case .mossBlink: CGRect(x: 44, y: 192, width: 44, height: 44)
        case .mossSquash: CGRect(x: 88, y: 192, width: 44, height: 44)
        case .mossTall: CGRect(x: 132, y: 192, width: 44, height: 44)
        case .mossRight: CGRect(x: 176, y: 192, width: 44, height: 44)
        case .mossUp: CGRect(x: 220, y: 192, width: 44, height: 44)
        case .mossLeafLeft: CGRect(x: 264, y: 192, width: 44, height: 44)
        case .mossLeafRight: CGRect(x: 308, y: 192, width: 44, height: 44)
        case .mossGlad: CGRect(x: 352, y: 192, width: 44, height: 44)
        case .mossGladUp: CGRect(x: 396, y: 192, width: 44, height: 44)
        case .mossWow: CGRect(x: 0, y: 236, width: 44, height: 44)
        case .mossSleep: CGRect(x: 44, y: 236, width: 44, height: 44)
        case .mossSleepLow: CGRect(x: 88, y: 236, width: 44, height: 44)
        case .mossBack: CGRect(x: 132, y: 236, width: 44, height: 44)
        case .mossBackLow: CGRect(x: 176, y: 236, width: 44, height: 44)
        }
    }

    /// The room it takes on a page: the body, without what a hat or an arm
    /// needs around it. It is in the middle of the foot of the cell.
    var place: CGSize {
        switch self {
        case .heroSit, .heroSitLow, .heroSitLeft, .heroSitFarLeft, .heroSitRight, .heroSitFarRight, .heroTapLeft, .heroTapRight, .heroSlump, .heroTurn, .heroTurnLow, .heroCheer, .heroCheerUp, .heroScratch, .heroScratchIn: CGSize(width: 32, height: 38)
        case .heroHold, .heroStand, .heroReach, .heroPush: CGSize(width: 32, height: 41)
        case .heroPortrait: CGSize(width: 38, height: 38)
        case .moss, .mossBlink, .mossSquash, .mossTall, .mossRight, .mossUp, .mossLeafLeft, .mossLeafRight, .mossGlad, .mossGladUp, .mossWow, .mossSleep, .mossSleepLow, .mossBack, .mossBackLow: CGSize(width: 24, height: 26)
        }
    }
}

extension FGSprite {
    /// What the hat of an outfit stands over the head of the hero, in drawing
    /// pixels: a speech bubble has to leave it free.
    var headroom: CGFloat {
        switch self {
        case .outfitBedroom: 9
        case .outfitBeach: 1
        case .outfitCabin: 8
        case .outfitCamp: 3
        case .outfitRooftop: 3
        case .outfitSpaceship: 3
        case .outfitSeabed: 9
        case .outfitGarden: 8
        case .outfitCastle: 14
        case .outfitChristmas: 7
        case .outfitNewYear: 7
        default: 0
        }
    }
}
