import Foundation
import PlayerCore
import SwiftUI
import UIKit
import XCTest

/// The touch buttons FGplay reads from a game's code, and where it puts them.
final class GameControlAnalyzerTests: XCTestCase {
    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-Controls-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    private func section(_ name: String, _ source: String) -> RGSSScriptSection {
        RGSSScriptSection(name: name, source: source, byteCount: source.utf8.count)
    }

    private func repeated(_ line: String, _ count: Int) -> String {
        Array(repeating: line, count: count).joined(separator: "\n")
    }

    // MARK: RPG Maker scripts

    private func labels(_ buttons: [GameControlPlan.Button]) -> [String: GameKeyboardKey] {
        Dictionary(buttons.map { ($0.label, $0.key) }, uniquingKeysWith: { first, _ in first })
    }

    /// Engine windows read OK and Atrás everywhere: the two buttons every
    /// RGSS game gets.
    private var engineWindows: RGSSScriptSection {
        section("Window_Selectable", repeated("if Input.trigger?(Input::C)\n  pbPlayDecisionSE\nend", 60)
            + "\n" + repeated("if Input.trigger?(Input::B)\n  pbPlayCancelSE\nend", 50))
    }

    func testClassicEssentialsGetsOnlyWhatTheMapAndPlayerRead() {
        let plan = GameControlAnalyzer.analyze(sections: [
            engineWindows,
            section("Walk_Run", """
                def pbCanRun?
                  return Input.press?(Input::A) && $PokemonGlobal.runningShoes
                end
                """),
            section("Scene_Map", """
                if Input.trigger?(Input::F5)
                  pbUseKeyItem
                end
                if $DEBUG
                  if Input.press?(Input::CTRL)
                    through = true
                  end
                end
                # if Input.trigger?(Input::ALT)
                """),
            section("PField_BerryPlants", "p berryData if Input.trigger?(Input::CTRL)"),
            section("PScreen_Bag", repeated("if Input.trigger?(Input::Y)\n  sort\nend", 12)),
            section("SpriteWindow", """
                if Input.repeat?(Input::R)
                  if self.index < @item_max-1
                    @index = [self.index+self.page_item_max, @item_max-1].min
                    self.top_row += self.page_row_max
                  end
                end
                if Input.repeat?(Input::L)
                  if self.index > 0
                    @index = [self.index-self.page_item_max, 0].max
                    self.top_row -= self.page_row_max
                  end
                end
                """),
            section("Debug_Menu", repeated("if Input.trigger?(Input::Z)\nend", 20))
        ])
        XCTAssertEqual(plan.source, .scripts)
        XCTAssertEqual(plan.center?.key, .enter)
        XCTAssertEqual(plan.center?.label, "OK")
        let ring = labels(plan.ring)
        XCTAssertEqual(ring["Atrás"], .escape)
        XCTAssertEqual(ring["Correr"], .leftShift)
        XCTAssertEqual(ring["Objeto"], .f5)
        // List windows page with L and R: whole pages in long lists.
        XCTAssertEqual(plan.extras.map(\.label), ["Pág. ↑", "Pág. ↓"])
        XCTAssertEqual(plan.extras.map(\.key), [.q, .w])
        XCTAssertEqual(plan.buttons.count, 6, "a bag's sort shortcut earns no button")
        // Debug-only, debug prints, comments and debug sections never count.
        XCTAssertFalse(plan.buttons.contains { [.leftControl, .leftAlt, .d, .s].contains($0.key) })
    }

    /// RPG Maker VX and VX Ace put these in every game for whoever makes it.
    /// They do nothing in a finished one.
    func testKeysOfTheTestPlayGetNoButton() {
        let plan = GameControlAnalyzer.analyze(sections: [
            engineWindows,
            section("Game_Player", """
                def dash?
                  return false if @move_route_forcing
                  return Input.press?(:A)
                end

                def debug_through?
                  $TEST && Input.press?(:CTRL)
                end

                def update_encounter
                  return if $TEST and Input.press?(Input::CTRL)   # During test play?
                end
                """),
            section("Scene_Map", """
                def update_call_menu
                  @menu_calling ||= Input.trigger?(:B)
                end

                def update_call_debug
                  if $TEST and Input.press?(Input::F9)    # F9 key during test play
                    $game_temp.next_scene = "debug"
                  end
                  SceneManager.call(Scene_Debug) if $TEST && Input.press?(:F9)
                end
                """)
        ])
        XCTAssertFalse(plan.buttons.contains { [.leftControl, .f9].contains($0.key) }, "\(plan.buttons)")
        XCTAssertEqual(labels(plan.ring)["Correr"], .leftShift)
    }

    /// Pokémon Z: FL's "Set the Controls" screen with Spanish names; its
    /// `buttonToKey` override sits in `=begin`/`=end` and the Win32 table is
    /// commented, so the engine's own keys reach every action.
    func testControlsScreenNamesTheButtonsTheGameReads() {
        let controls = """
            module Keys
              CONTROLSLIST = {
                _INTL("Espacio") => 0x08,
                _INTL("Enter") => 0x0D,
                _INTL("Alt") => 0x12,
                _INTL("Esc") => 0x1B,
                _INTL("Espacio") => 0x20,
                _INTL("Pag Arriba") => 0x21,
                _INTL("Pag Abajo") => 0x22,
                _INTL("Abajo") => 0x28,
                _INTL("A") => 0x41, _INTL("C") => 0x43, _INTL("D") => 0x44, _INTL("S") => 0x53,
                _INTL("X") => 0x58, _INTL("Z") => 0x5A, _INTL("F5") => 0x74
              }
              def self.defaultControls
                return [
                  ControlConfig.new(_INTL("Abajo"),_INTL("Abajo")),
                  ControlConfig.new(_INTL("Aceptar"),_INTL("C")),
                  ControlConfig.new(_INTL("Aceptar"),_INTL("Enter")),
                  ControlConfig.new(_INTL("Cancelar/Pausa"),_INTL("X")),
                  ControlConfig.new(_INTL("Correr/Acción"),_INTL("Z")),
                  ControlConfig.new(_INTL("Turbo"),_INTL("Alt")),
                  ControlConfig.new(_INTL("Obj. registrado"),_INTL("F5")),
                  ControlConfig.new(_INTL("Desp. abajo"),_INTL("Pag Abajo")),
                  ControlConfig.new(_INTL("Curar"),_INTL("A")),
                  ControlConfig.new(_INTL("Vuelo"),_INTL("S")),
                  ControlConfig.new(_INTL("Radar"),_INTL("D"))
                ]
              end
            end
            =begin
            module Input
              def buttonToKey(button)
                case button
                  when Input::A # Z, W, Y, Shift
                    return $PokemonSystem.getGameControlCodes(_INTL("Curar"))
                end
              end
            end
            =end
            """
        let plan = GameControlAnalyzer.analyze(sections: [
            section("PSystem_Controls", """
                module Input
                  # def self.buttonToKey(button)
                  #   case button
                  #     when Input::A
                  #       return [0x41] # A
                  #   end
                  # end
                end
                """),
            section("Controles", controls),
            engineWindows,
            section("Walk_Run", "def pbCanRun?\n  return Input.press?(Input::A) && $PokemonGlobal.runningShoes\nend"),
            section("Scene_Map", "if Input.trigger?(Input::F5)\n  pbUseKeyItem\nend\nif $DEBUG and Input.press?(Input::F9)\nend"),
            section("Menu Mejorado", """
                if Input.trigger?(Input::X) && $PokemonBag.pbQuantity(:POKEVIAL) > 0
                end
                if Input.trigger?(Input::Y) && $PokemonBag.pbQuantity(:POKERIDER) > 0
                end
                if Input.trigger?(Input::Z) && $PokemonBag.pbQuantity(:DEXNAV) > 0
                end
                """),
            section("TurboNuevo", "if $CanToggle && trigger?(Input::L) || trigger?(Input::ALT)\n  speedup\nend"),
            section("SpriteWindow", "if Input.repeat?(Input::R)\nend"),
            section("Screenshot", "pbScreenCapture if Input.trigger?(Input::F8)")
        ])
        XCTAssertEqual(plan.controlsScript, "Controles")
        XCTAssertEqual(plan.center?.gameName, "Aceptar")
        XCTAssertEqual(plan.center?.label, "OK", "OK and Atrás keep their names")
        XCTAssertEqual(plan.ring.first?.label, "Atrás")
        let ring = labels(plan.ring)
        XCTAssertEqual(ring["Correr"], .leftShift, "the engine's Shift reaches Correr/Acción")
        XCTAssertEqual(ring["Obj. reg."], .f5, "long names are shortened to fit the button")
        let all = labels(plan.buttons)
        XCTAssertEqual(all["Curar"], .a, "pause menu item shortcuts")
        XCTAssertEqual(all["Vuelo"], .s)
        XCTAssertEqual(all["Radar"], .d)
        XCTAssertNil(all["Turbo"], "FGplay's fast-forward replaces the game's own speed-up")
        XCTAssertFalse(plan.buttons.contains { $0.key == .leftAlt })
        XCTAssertEqual(labels(plan.extras)["Desp. ↓"], .w, "Pag Abajo is R in the classic table; the engine's R key is W")
        XCTAssertEqual(plan.buttons.first { $0.key == .w }?.gameName, "Desp. abajo")
        XCTAssertEqual(plan.buttons.first { $0.key == .leftShift }?.gameName, "Correr/Acción")
        XCTAssertFalse(plan.buttons.contains { [.f8, .f9, .q, .leftControl].contains($0.key) },
                       "screenshots, debug and an unlisted speed-up key are not the game's controls")
    }

    /// Pokémon Iberia, Titan and Uranium: the controls screen is active and
    /// gives each action its own keys, so Correr must send Z, not Shift.
    func testActiveControlsScriptDecidesTheRealKeys() {
        let iberia = GameControlAnalyzer.analyze(sections: [
            section("PokemonControls", """
                module Input
                  def self.buttonToKey(button)
                    case button
                      when Input::A
                        return [0x5A,0x10] # Z, Shift
                      when Input::L
                        return [0x51,0x21] # Q, Page Up
                      when Input::F5
                        return [0x74] # F5
                    end
                  end
                end
                """),
            section("Controles", """
                module Keys
                  CONTROLSLIST = { _INTL("C") => 0x43, _INTL("Enter") => 0x0D, _INTL("X") => 0x58,
                    _INTL("Esc") => 0x1B, _INTL("Z") => 0x5A, _INTL("Page Up") => 0x21, _INTL("F5") => 0x74 }
                  def self.defaultControls
                    return [
                      ControlConfig.new(_INTL("Action"),_INTL("C")),
                      ControlConfig.new(_INTL("Action"),_INTL("Enter")),
                      ControlConfig.new(_INTL("Cancel"),_INTL("X")),
                      ControlConfig.new(_INTL("Cancel"),_INTL("Esc")),
                      ControlConfig.new(_INTL("Run"),_INTL("Z")),
                      ControlConfig.new(_INTL("Scroll up"),_INTL("Page Up")),
                      ControlConfig.new(_INTL("Registered/Sort"),_INTL("F5"))
                    ]
                  end
                end
                module Input
                  class << self
                    alias :buttonToKeyOldFL :buttonToKey
                    def buttonToKey(button)
                      case button
                        when Input::A # Z, Shift
                          return $PokemonSystem.getGameControlCodes(_INTL("Run"))
                        when Input::B # X, ESC
                          return $PokemonSystem.getGameControlCodes(_INTL("Cancel"))
                        when Input::C # C, ENTER, Space
                          return $PokemonSystem.getGameControlCodes(_INTL("Action"))
                        when Input::L # Page Up
                          return $PokemonSystem.getGameControlCodes(_INTL("Scroll up"))
                        when Input::F5 # F5
                          return $PokemonSystem.getGameControlCodes(_INTL("Registered/Sort"))
                        else
                          return buttonToKeyOldFL(button)
                      end
                    end
                  end
                end
                """),
            engineWindows,
            section("Walk_Run", "def pbCanRun?\n  return Input.press?(Input::A) && $PokemonGlobal.runningShoes\nend"),
            section("Scene_Map", "if Input.trigger?(Input::F5)\n  pbUseKeyItem\nend"),
            section("SpriteWindow", "if Input.repeat?(Input::L)\nend")
        ])
        let ring = labels(iberia.ring)
        XCTAssertEqual(ring["Correr"], .z, "the game only accepts Z for running")
        XCTAssertEqual(ring["Obj. reg."], .f5, "English names come in Spanish")
        XCTAssertEqual(labels(iberia.extras)["Pág. ↑"], .pageUp, "Scroll up is Page Up only")
        XCTAssertEqual(iberia.buttons.first { $0.key == .z }?.gameName, "Run")

        // Uranium: rows of a binding menu and a keyboard hash; the gamepad
        // hash beside it is not a key table. Its rows swap the page names.
        let uranium = GameControlAnalyzer.analyze(sections: [
            section("Control Binding", """
                module KeyBindings
                  CONTROLS = [
                    [Input::UP, _INTL("Up"), true],
                    [Input::C, _INTL("Action"), true],
                    [Input::B, _INTL("Cancel"), true],
                    [Input::A, _INTL("Run"), false],
                    [Input::F5, _INTL("Registered Item"), false],
                    [Input::L, _INTL("Scroll down"), false],
                    [Input::R, _INTL("Scroll up"), false]
                  ]
                  def self.getDefaultKeyboard
                    return {
                      Input::C => [0x43, 0x0D, 0x20], #C, Enter, Space
                      Input::B => [0x58, 0x1B], #X, Escape
                      Input::A => [0x5A], #Z
                      Input::F5 => [0x74], #F5
                      Input::L => [0x21], #Page UP
                      Input::R => [0x22] #Page Down
                    }
                  end
                  def self.getDefaultController
                    return {
                      Input::C => [12], #A
                      Input::A => [14], #X
                      Input::F5 => [15] #Y
                    }
                  end
                end
                """),
            engineWindows,
            section("Walk_Run", "def pbCanRun?\n  return Input.press?(Input::A) && $PokemonGlobal.runningShoes\nend"),
            section("Scene_Map", "if Input.trigger?(Input::F5)\n  pbUseKeyItem\nend"),
            section("SpriteWindow", """
                if Input.repeat?(Input::R)
                  self.top_row += self.page_row_max
                end
                if Input.repeat?(Input::L)
                  self.top_row -= self.page_row_max
                end
                """)
        ])
        XCTAssertEqual(uranium.controlsScript, "Control Binding")
        XCTAssertEqual(labels(uranium.extras)["Pág. ↑"], .pageUp, "the lists page up with it, whatever its row says")
        XCTAssertEqual(labels(uranium.extras)["Pág. ↓"], .pageDown)
        XCTAssertEqual(labels(uranium.ring)["Correr"], .z)
        XCTAssertEqual(labels(uranium.ring)["Obj. reg."], .f5)
        XCTAssertEqual(uranium.center?.key, .enter)
    }

    /// Pokémon Iberia runs while OK is held: the screen's "Run" on Z is then
    /// not the running job; it keeps the game's name, and battle (Mega
    /// Evolution) puts it round OK.
    func testTheCodeDecidesWhichInputDoesAJob() {
        let plan = GameControlAnalyzer.analyze(sections: [
            section("Controles", """
                [Input::C, _INTL("Aceptar"), [0x43]],
                [Input::B, _INTL("Cancelar"), [0x58]],
                [Input::A, _INTL("Run"), [0x5A]],
                """),
            engineWindows,
            section("Walk_Run", "def pbCanRun?\n  return Input.press?(Input::C) &&\n    $PokemonGlobal.runningShoes\nend"),
            section("PokeBattle_Scene", "elsif Input.trigger?(Input::A)   # Use Mega Evolution")
        ])
        let run = try? XCTUnwrap(plan.buttons.first { $0.key == .z })
        XCTAssertEqual(run?.slot, .ring, "battle reads are play")
        XCTAssertNil(run?.role)
        XCTAssertEqual(run?.label, "Correr", "the game's own name is kept")
    }

    /// Sombria: actions the screen lists but no code reads get no button;
    /// the registered-item keys the map reads through a list do.
    func testListedButUnreadActionsGetNoButton() {
        let plan = GameControlAnalyzer.analyze(sections: [
            section("PSystem_Controls", """
                module Input
                  F3 = 30
                  F4 = 31
                  ITEMKEYS      = [Input::F5,Input::F4,Input::F3]
                  DEFAULT_KEY_BINDINGS = {
                    Input::A     => [0x5A, 0x10],     # Z, Shift
                    Input::Z     => [0x44],           # D
                    Input::F3    => [0x72],
                    Input::F4    => [0x73],
                    Input::F5    => [0x74]
                  }
                end
                """),
            section("PScreen_Controls", """
                CONFIGURABLE_ACTIONS = [
                  [Input::UP,      _INTL("Arriba"),       [0x26],           nil],
                  [Input::C,       _INTL("Aceptar"),      [0x43,0x0D,0x20], 0x0001],
                  [Input::B,       _INTL("Cancelar"),     [0x58,0x1B],      0x0002],
                  [Input::A,       _INTL("Menú/Correr"),  [0x5A,0x10],      0x0004],
                  [Input::Z,       _INTL("Especial"),     [0x44],           nil],
                ]
                """),
            engineWindows,
            section("Scene_Map", """
                for keyNumber in 0...Input::ITEMKEYS.size
                  if Input.trigger?(Input::ITEMKEYS[keyNumber]) && $PokemonTemp
                    $PokemonTemp.keyItemCalling = keyNumber
                  end
                end
                if Input.trigger?(Input::A)
                  $PokemonGlobal.runtoggle = !$PokemonGlobal.runtoggle
                end
                """)
        ])
        let ring = labels(plan.ring)
        XCTAssertEqual(ring["Correr"], .leftShift, "Menú/Correr is the running button")
        XCTAssertEqual(ring["Objeto"], .f5)
        XCTAssertNotNil(ring["F4"])
        XCTAssertNotNil(ring["F3"])
        XCTAssertFalse(plan.buttons.contains { $0.key == .d }, "Especial is listed but nothing reads it")
    }

    /// Pokémon Añil: Essentials v21 on the engine's input; its controls help
    /// is a picture. Its pause menu shows "[A] Vial", "[S] Volar" and "[D]
    /// Radar": item shortcuts the player needs, labelled with their letters.
    /// Its own speed-up (Alt, also Q) gets no button, and F1 opens the
    /// engine's key window, which iOS does not have.
    func testAnilItemShortcutsAreButtonsAndItsTurboIsNot() {
        let plan = GameControlAnalyzer.analyze(sections: [
            section("Input", """
                module Input
                  USE      = C
                  BACK     = B
                  ACTION   = A
                  JUMPUP   = X
                  JUMPDOWN = Y
                  SPECIAL  = Z
                  AUX1     = L
                  AUX2     = R
                end
                """),
            engineWindows,
            section("Scene_Map", """
                if Input.trigger?(Input::USE)
                  $game_temp.interact_calling = true
                elsif Input.trigger?(Input::BACK)
                  $game_temp.menu_calling = true
                elsif Input.trigger?(Input::SPECIAL)
                  $game_temp.ready_menu_calling = true
                elsif Input.press?(Input::F9)
                  $game_temp.debug_calling = true if $DEBUG
                end
                """),
            section("Game_Player", "def can_run?\n  return ($PokemonSystem.runstyle == 1) ^ Input.press?(Input::ACTION)\nend"),
            section("PauseMenuDP_Script", """
                if Input.trigger?(Input::JUMPDOWN) && $bag.has?(:POKERIDER) && ADD_POKERIDER_SHORTCUT_IN_MENU
                  use_pokerider
                elsif Input.trigger?(Input::JUMPUP) && ( $bag.has?(:VIAL) || $bag.has?(:EMPTYVIAL) )
                  use_vial
                elsif Input.trigger?(Input::AUX2) && ( $bag.has?(:INFREPEL) || $bag.has?(:INFREPELOFF) )
                  toggle_repel
                elsif Input.trigger?(Input::SPECIAL) && $bag.has?(:RADAR)
                  use_radar
                end
                """),
            section("PauseMenuDP_shortcuts", """
                textpos = [['[S] Volar', TEXT_X, y_pos, 0, base_color, shadow_color, true]]
                textpos.push(["[A] Vial (#{$PokemonGlobal.vial_charges}/#{$PokemonGlobal.max_vial_charges})", TEXT_X, y, 0])
                textpos.push(['[D] Radar', TEXT_X, y_pos, 0, base_color, shadow_color, true])
                textpos.push([_INTL('[F1] Controles'), Graphics.width - 155, Graphics.height - 30, 0])
                """),
            section("Turbo", """
                module Input
                  def self.update
                    pbScreenCapture if trigger?(Input::F8)
                    if $CanToggle && (trigger?(Input::ALT) || (trigger?(Input::AUX1) && !Input.text_input))
                      $GameSpeed += 1
                    end
                  end
                end
                """),
            section("UI_Options", repeated("cmds.push(($PokemonMap.flashUsed ? \"[Y]\" : \"[  ]\") + \" \" + _INTL(\"Flash\"))", 2))
        ])
        XCTAssertNil(plan.controlsScript)
        let byKey = Dictionary(plan.buttons.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(byKey[.leftShift]?.label, "Correr")
        for (key, letter) in [(GameKeyboardKey.a, "A"), (.s, "S"), (.d, "D")] {
            XCTAssertEqual(byKey[key]?.label, letter, "the game shows [\(letter)]: the button keeps its letter")
            XCTAssertEqual(byKey[key]?.slot, .ring, "\(letter) sits round OK")
        }
        XCTAssertEqual(byKey[.a]?.gameName, "Vial")
        XCTAssertEqual(byKey[.s]?.gameName, "Volar")
        XCTAssertNotNil(byKey[.w], "the infinite repel shortcut")
        XCTAssertFalse(plan.buttons.contains { $0.role == .speed || $0.label == "Turbo" })
        XCTAssertFalse(plan.buttons.contains { [.leftAlt, .q, .f1, .f8].contains($0.key) },
                       "speed-up, the engine's key window and screenshots get no button")
    }

    /// Nova: an options page lists the remappable controls with English,
    /// generic names; the job the map gives each one names the button.
    func testOptionsPageControlsTakeTheirJobName() {
        let option = { (key: String, name: String, input: String) in
            """
            MenuHandlers.add(:options_menu, :\(key), {
              "page"        => :controls,
              "name"        => _INTL("\(name)"),
              "type"        => :control,
              "parameters"  => Input::\(input),
              "description" => _INTL("…")
            })
            """
        }
        let plan = GameControlAnalyzer.analyze(sections: [
            section("004_Input", """
                module Input
                  ACTION                = A   # 11
                  BACK                  = B   # 12
                  USE                   = C   # 13
                  QUICK_UP   = JUMPUP   = X   # 14
                  QUICK_DOWN = JUMPDOWN = Y   # 15
                  DEFAULT_INPUT_MAPPINGS = {
                    self::USE        => [[:SPACE, :RETURN], []],
                    self::BACK       => [[:ESCAPE],         []],
                    self::ACTION     => [[:BACKSPACE],      []],
                    self::QUICK_UP   => [[:PAGEUP],         []],
                    self::QUICK_DOWN => [[:PAGEDOWN],       []]
                  }
                  DEFAULT_INPUT_MAPPINGS_REMAPPABLE = {
                    self::USE        => [:C,  :A],
                    self::BACK       => [:X,  :B],
                    self::ACTION     => [:Z,  :X],
                    self::QUICK_UP   => [:A,  :LEFTSHOULDER],
                    self::QUICK_DOWN => [:S,  :RIGHTSHOULDER]
                  }
                end
                """),
            section("UI_Options", [option("control_use", "Use", "USE"), option("control_back", "Back", "BACK"),
                                   option("control_action", "Action", "ACTION"),
                                   option("control_jump_up", "Quick Up", "QUICK_UP"),
                                   option("control_jump_down", "Quick Down", "QUICK_DOWN")].joined(separator: "\n")),
            engineWindows,
            section("Scene_Map", """
                if Input.trigger?(Input::ACTION)
                  $game_temp.menu_calling = true
                elsif Input.trigger?(Input::QUICK_UP) || Input.trigger?(Input::QUICK_DOWN)
                  $game_temp.ready_menu_calling = true
                end
                """),
            section("Game_Player", "def can_run?\n  return Input.press?(Input::BACK)\nend")
        ])
        let ring = labels(plan.ring)
        XCTAssertEqual(ring["Menú"], .z, "Action opens the menu; Z is its default key")
        XCTAssertEqual(ring["Objeto"], .a, "Quick Up opens the ready menu")
        XCTAssertEqual(ring["Rápido ↓"], .s)
        XCTAssertNil(ring["Correr"], "holding Atrás runs")
        XCTAssertEqual(plan.buttons.first { $0.key == .z }?.gameName, "Action")
    }

    /// Rejuvenation: a help screen of "Keys:   Action" lines. Each key gets
    /// its first job; a `$joiplay ? … : …` line counts its usual branch.
    func testHelpScreenLinesNameEachKey() {
        let plan = GameControlAnalyzer.analyze(sections: [
            section("Scripts/Controls.rb", """
                @texts.push [_INTL("C / Enter / Space:   Select"), X, Y, 0]
                @texts.push [_INTL("X / Escape:   Cancel"), X, Y, 0]
                @texts.push [_INTL("Q (PgUp) / W (PgDn):   Previous Page / Next Page"), X, Y, 0]
                @texts.push [$joiplay || $kirin ? _INTL("L (hold) / T:   Speed Up") : _INTL("Tab / M:   Toggle Speed Up"), X, Y, 0]
                @texts.push [_INTL("F12:   Soft Reset"), X, Y, 0]
                @texts.push [$joiplay ? _INTL("H (hold) / Z:   Run") : _INTL("Shift (hold) / Z:   Run"), X, Y, 0]
                @texts.push [_INTL("S:   Registered Item"), X, Y, 0]
                @texts.push [_INTL("S (hold):   Text Log"), X, Y, 0]
                @texts.push [blindstep ? _INTL("D:   Coordinates") : _INTL("D:   Quick Save"), X, Y, 0]
                @texts.push [_INTL("A:   Mega / Z-Move"), X, Y, 0]
                """),
            engineWindows,
            section("Walk_Run", "def pbCanRun?\n  return Input.press?(Input::A) && $PokemonGlobal.runningShoes\nend"),
            section("Scene_Map", """
                if Input.trigger?(Input::Y)
                  pbUseKeyItem
                elsif Input.trigger?(Input::Z)
                  pbQuickSave
                end
                if Input.triggerex?(:M)
                  toggle_speed_up
                end
                """),
            section("Battle_Scene", "if Input.trigger?(Input::X)\n  mega\nend\nif Input.trigger?(Input::L)\nend")
        ])
        XCTAssertEqual(plan.controlsScript, "Scripts/Controls.rb")
        let ring = labels(plan.ring)
        XCTAssertEqual(ring["Correr"], .leftShift)
        XCTAssertEqual(ring["Obj. reg."], .s)
        XCTAssertEqual(ring["Guardar"], .d, "blindstep is off: D is Quick Save")
        let all = labels(plan.buttons)
        XCTAssertEqual(all["Mega"], .a)
        XCTAssertEqual(all["Pág. ←"], .q)
        XCTAssertFalse(plan.buttons.contains { $0.key == .m || $0.label == "Turbo" }, "its speed-up gets no button")
        XCTAssertFalse(plan.buttons.contains { [.h, .t, .tab, .f12].contains($0.key) },
                       "only the branch the player sees counts; function keys are the system's")
    }

    func testGameDefinedInputsUseTheirWin32KeyTable() {
        let controls = """
            module Input
              A     = 11
              M     = 31
              def self.buttonToKey(button)
                case button
                when Input::A
                  return [0x5A,0x10] # Z, Shift
                when Input::M
                  return [0x4D]
                end
              end
            end
            """
        let plan = GameControlAnalyzer.analyze(sections: [
            section("PSystem_Controls", controls),
            section("Scene_Map", repeated("Input.trigger?(Input::C)", 30) + "\n" + repeated("Input.trigger?(Input::B)", 30)
                + "\n" + repeated("if Input.trigger?(Input::M)\n  pbPhone\nend", 6)
                + "\n" + repeated("Input.press?(Input::A)", 3)
                + "\nif Input.triggerex?(0x50)\n  pbCamera\nend"),
            section("Minijuego", "Input.triggerex?(0x4B)\nInput.triggerex?(0x4B)\nInput.triggerex?(:DELETE)\nInput.triggerex?(:DELETE)")
        ])
        XCTAssertTrue(plan.buttons.contains { $0.key == .m && $0.label == "M" }, "Input::M reaches the M key")
        XCTAssertEqual(plan.buttons.first { $0.id == "rgss:A" }?.key, .leftShift, "Shift is in the game's A list")
        XCTAssertTrue(plan.buttons.contains { $0.key == .p }, "a raw key the map reads gets a button")
        XCTAssertTrue(plan.buttons.contains { $0.key == .k && $0.slot == .extra },
                      "a letter a minigame reads is the game's own key: above")
        XCTAssertFalse(plan.buttons.contains { $0.key == .delete }, "editing keys belong to the keyboard")
    }

    /// Pokémon Ópalo and Realidea: a following-Pokémon script reopens
    /// `Scene_Map` to rotate the party with X and Z, and the game's own key
    /// table adds inputs that several scripts read (a text skip, a Morse
    /// minigame) or that only one screen reads (a trainer card's badges).
    func testMapCodeInOtherScriptsAndTheGamesOwnInputs() {
        let plan = GameControlAnalyzer.analyze(sections: [
            section("PSystem_Controls", """
                module Input
                  V     = 35
                  RAYA  = 36
                  E     = 37
                  def self.buttonToKey(button)
                    case button
                    when Input::V
                      return [0x56]
                    when Input::RAYA
                      return [0x6D]
                    when Input::E
                      return [0x45]
                    end
                  end
                end
                """),
            engineWindows,
            section("Following", """
                class Scene_Map
                  alias follow_update update
                  def update
                    follow_update
                    if Input.trigger?(Input::X) && $Trainer.party.size > 1
                      tparty.push(tparty.delete_at(0))
                    end
                    if Input.trigger?(Input::Z) && $Trainer.party.size > 1
                      $Trainer.party.insert(0,$Trainer.party.pop)
                    end
                  end
                end
                class PokemonScreen
                  def pbStart
                    Input.trigger?(Input::Y)
                  end
                end
                """),
            section("Messages", "if Input.press?(Input::V) #skip text\n  skip\nend"),
            section("Morse", "if Input.trigger?(Input::RAYA) || Input.trigger?(Input::RIGHT)\nend\nif Input.trigger?(Input::V)\nend"),
            section("TrainerCard", "if Input.trigger?(Input::E) && $Trainer.badges[2]\n  showBadge(2)\nend")
        ])
        let ring = Set(plan.ring.map(\.key))
        XCTAssertTrue(ring.isSuperset(of: [.a, .d]), "X and Z rotate the party on the map")
        XCTAssertFalse(plan.buttons.contains { $0.key == .s }, "Y is read by a menu class, not the map")
        XCTAssertEqual(plan.extras.first { $0.key == .v }?.label, "V", "two scripts read the game's V")
        XCTAssertFalse(plan.buttons.contains { $0.key == .numpadMinus },
                       "RAYA is one minigame's key, which the arrows also reach")
        XCTAssertFalse(plan.buttons.contains { $0.key == .e }, "a trainer card's badge key is not a control")
    }

    func testUnreadableGamesGetTheEngineButtons() {
        let plan = GameControlAnalyzer.analyze(sections: [])
        XCTAssertEqual(plan.source, .defaults)
        XCTAssertEqual(plan.center?.key, .enter)
        XCTAssertEqual(plan.buttons.map(\.label), ["OK", "Atrás", "Correr"])
        XCTAssertEqual(Set(plan.buttons.map(\.key)), [.enter, .escape, .leftShift])

        // A script loader shows almost nothing: the engine's buttons, plus a
        // letter its own code reads; a base button only mentioned earns none.
        let loader = GameControlAnalyzer.analyze(sections: [
            section("Main", "Input.trigger?(Input::B)\nInput.triggerex?(:M)\nInput.triggerex?(:M)\nInput.trigger?(Input::L)")
        ])
        XCTAssertEqual(loader.source, .defaults)
        XCTAssertEqual(Set(loader.buttons.map(\.key)), [.enter, .escape, .leftShift, .m])
    }

    func testGameNamesBecomeButtonLabels() {
        XCTAssertEqual(GameControlAnalyzer.buttonLabel(fromGameName: "Correr/Acción", role: .run), "Correr")
        XCTAssertEqual(GameControlAnalyzer.buttonLabel(fromGameName: "Menú/Correr", role: .run), "Correr")
        XCTAssertEqual(GameControlAnalyzer.buttonLabel(fromGameName: "Registered/Sort", role: .item), "Obj. registrado")
        XCTAssertEqual(GameControlAnalyzer.buttonLabel(fromGameName: "Scroll down", role: nil), "Pág. abajo")
        XCTAssertEqual(GameControlAnalyzer.buttonLabel(fromGameName: "Curar", role: nil), "Curar")
        XCTAssertNil(GameControlAnalyzer.buttonLabel(fromGameName: "Action", role: .menu))
        XCTAssertNil(GameControlAnalyzer.buttonLabel(fromGameName: "Especial", role: nil))
    }

    func testMapEventsCountButtonConditionsAndScriptCommands() throws {
        let root = workspace.appendingPathComponent("Eventos", isDirectory: true)
        let map = MarshalEventFixture.map(commands: [
            (111, [.integer(11), .integer(14)]),   // Conditional branch: button X
            (111, [.integer(11), .integer(14)]),
            (355, [.string("if Input.trigger?(Input::Z)")]),
            (101, [.string("Hola")])
        ])
        try RGSSFixtureBuilder.makeGame(
            at: root, ini: "[Game]\r\nLibrary=RGSS104E.dll\r\nScripts=Data\\Scripts.rxdata\r\n",
            scripts: [("Main", repeated("Input.trigger?(Input::C)", 20) + "\n" + repeated("Input.trigger?(Input::B)", 20))],
            extraFiles: ["Data/Map001.rxdata": map])
        let detected = try EngineDetector.detectGame(at: root)
        let plan = GameControlAnalyzer.analyze(detected)
        XCTAssertEqual(plan.eventFileCount, 1)
        XCTAssertEqual(plan.buttons.first { $0.id == "rgss:X" }?.uses, 6, "two event checks, three points each")
        XCTAssertEqual(plan.buttons.first { $0.id == "rgss:Z" }?.uses, 3)
    }

    // MARK: GameMaker

    func testGameMakerKeysComeFromChecksAndConfigurableKeys() {
        // Proyecto Reloaded's shape: configurable Z/X/Enter, Ctrl checked
        // directly, every digit named by a key-setup screen.
        var scores: [Int: Int] = [90: 33, 88: 37, 13: 27, 17: 19, 67: 15, 86: 14, 27: 15, 18: 13, 32: 13,
                                  113: 13, 115: 11, 37: 42, 38: 40, 8: 11, 65: 8]
        for digit in 48...57 { scores[digit] = 13 }
        let plan = GameControlAnalyzer.gameMakerPlan(keyScores: scores, escapeClosesGame: false,
                                                     f4TogglesFullscreen: false)
        XCTAssertEqual(plan.source, .gameMaker)
        XCTAssertEqual(plan.center?.key, .z)
        XCTAssertEqual(plan.ring.first?.key, .x)
        XCTAssertEqual(plan.ring.first?.label, "Atrás")
        XCTAssertEqual(Set(plan.ring.map(\.key)), [.x, .enter, .leftControl, .c, .v])
        XCTAssertTrue(plan.extras.contains { $0.key == .escape })
        XCTAssertFalse(plan.buttons.contains { $0.key.category == .numbers }, "a key-setup screen is not a button")
        XCTAssertFalse(plan.buttons.contains { $0.key == .left || $0.key == .backspace })

        let closing = GameControlAnalyzer.gameMakerPlan(keyScores: scores, escapeClosesGame: true,
                                                        f4TogglesFullscreen: true)
        XCTAssertFalse(closing.buttons.contains { $0.key == .escape || $0.key == .f4 },
                       "Escape would quit the game; F4 toggles the window")
    }

    func testGameMakerKeyTableNamesTheButtons() {
        // Proyecto Reloaded's key table: map (`ex`), battle (`bt`), menus,
        // screens of their own, the title screen and a second player.
        let table: [String: Int] = [
            "key_ex_accion": 90, "key_global_accion": 90, "key_menu_accion": 90, "key_bt_Ataque1": 90,
            "key_ex_correr": 88, "key_menu_cancel": 88, "key_obj_cancel": 88, "key_bt_Ataque2": 88,
            "key_menu_principal": 13, "key_ex_dialogo3": 13,
            "key_ex_pescar": 67, "key_bt_Ataque3": 67, "key_obj_orden": 67,
            "key_ex_bicicleta": 86, "key_bt_Ataque4": 86, "key_bt_baya_safari": 86,
            "key_ex_sacar_pokemon": 66, "key_bt_ball": 66,
            "key_ex_decoracion": 68, "key_bt_cancelar_cambio": 68,
            "key_bt_cambio": 83, "key_obj_tirar": 83,
            "key_menu_pokemon": 32, "key_obj_usar": 32,
            "key_obj_pag_arriba": 33, "key_obj_pag_abajo": 34,
            "key_ex_arriba": 38, "key_ex_abajo": 40,
            "key_ex_mo1_corte": 49, "key_ex_mo2_vuelo": 50, "key_ex_mo3_surf": 51, "key_ex_mo4_fuerza": 52,
            "key_ex_mo5_destello": 53, "key_ex_mo6_golpe_roca": 54, "key_ex_mo7_buceo": 55,
            "key_ex_hab_externas": 56, "key_ex_xpod": 57,
            "key_global_captura_pantalla": 120, "key_captura_pantalla": 120, "key_global_fullscreen": 115,
            "key_global_salir": 27, "key_ini_opciones": 122, "key_p2_Ataque1": 81, "key_obj_home": 36
        ]
        let plan = GameControlAnalyzer.gameMakerPlan(keyScores: [90: 33, 88: 37, 113: 13], escapeClosesGame: false,
                                                     f4TogglesFullscreen: false, namedKeys: table)
        XCTAssertEqual(plan.source, .gameMaker)
        XCTAssertEqual(plan.center?.key, .z)
        XCTAssertEqual(plan.ring.map(\.label), ["Atrás", "Menú", "Bicicleta", "Pescar", "Sacar"],
                       "the map's job names the key; battle and menu jobs follow in its name")
        XCTAssertEqual(plan.ring.first { $0.key == .enter }?.role, .menu)
        XCTAssertEqual(plan.buttons.first { $0.key == .v }?.gameName, "Bicicleta / ataque4 / baya safari")
        XCTAssertEqual(Array(plan.extras.prefix(2).map(\.label)), ["Pág. ↑", "Pág. ↓"])
        XCTAssertEqual(plan.buttons.first { $0.key == .d }?.label, "Decor.", "a long name is cut to fit")
        XCTAssertTrue(plan.extras.contains { $0.key == .space && $0.label == "Pokémon" })
        XCTAssertTrue(plan.extras.contains { $0.key == .s && $0.label == "Cambio" })
        XCTAssertFalse(plan.buttons.contains { $0.key.category == .numbers }, "one key per move: the keyboard")
        XCTAssertFalse(plan.buttons.contains { [.f9, .f4, .escape, .f11, .q, .home, .up].contains($0.key) },
                       "screenshots, the window, the title screen, player two and list jumps get no button")
    }

    func testVirtualKeyAndScancodeNames() {
        XCTAssertEqual(GameControlAnalyzer.virtualKey(0x5A), .z)
        XCTAssertEqual(GameControlAnalyzer.virtualKey(0x31), .digit1)
        XCTAssertEqual(GameControlAnalyzer.virtualKey(0x74), .f5)
        XCTAssertEqual(GameControlAnalyzer.scancodeKey("RETURN"), .enter)
        XCTAssertEqual(GameControlAnalyzer.scancodeKey("LSHIFT"), .leftShift)
        XCTAssertEqual(GameControlAnalyzer.scancodeKey("m"), .m)
    }
}

/// Minimal RPG::Map Marshal data: one event, one page, the given commands.
enum MarshalEventFixture {
    enum Value { case integer(Int), string(String) }

    static func map(commands: [(Int, [Value])]) -> Data {
        var symbols: [String: Int] = [:]
        var bytes: [UInt8] = [4, 8]
        func symbol(_ name: String) {
            if let index = symbols[name] {
                bytes += [UInt8(ascii: ";")] + RGSSFixtureBuilder.marshalInteger(index)
            } else {
                symbols[name] = symbols.count
                bytes += [UInt8(ascii: ":")] + RGSSFixtureBuilder.marshalInteger(name.utf8.count) + Array(name.utf8)
            }
        }
        func object(_ name: String, ivars: Int) {
            bytes += [UInt8(ascii: "o")]
            symbol(name)
            bytes += RGSSFixtureBuilder.marshalInteger(ivars)
        }
        func value(_ value: Value) {
            switch value {
            case .integer(let number): bytes += [UInt8(ascii: "i")] + RGSSFixtureBuilder.marshalInteger(number)
            case .string(let text): bytes += RGSSFixtureBuilder.marshalString(Array(text.utf8))
            }
        }
        object("RPG::Map", ivars: 2)
        symbol("@data")
        bytes += [UInt8(ascii: "u")]
        symbol("Table")
        bytes += RGSSFixtureBuilder.marshalInteger(4) + [0, 0, 0, 0]
        symbol("@events")
        bytes += [UInt8(ascii: "{")] + RGSSFixtureBuilder.marshalInteger(1)
        bytes += [UInt8(ascii: "i")] + RGSSFixtureBuilder.marshalInteger(1)
        object("RPG::Event", ivars: 1)
        symbol("@pages")
        bytes += [UInt8(ascii: "[")] + RGSSFixtureBuilder.marshalInteger(1)
        object("RPG::Event::Page", ivars: 1)
        symbol("@list")
        bytes += [UInt8(ascii: "[")] + RGSSFixtureBuilder.marshalInteger(commands.count)
        for (code, parameters) in commands {
            object("RPG::EventCommand", ivars: 3)
            symbol("@code")
            value(.integer(code))
            symbol("@indent")
            value(.integer(0))
            symbol("@parameters")
            bytes += [UInt8(ascii: "[")] + RGSSFixtureBuilder.marshalInteger(parameters.count)
            parameters.forEach(value)
        }
        return Data(bytes)
    }
}

/// Where the automatic layout puts the controls.
@MainActor
final class IOSControlArrangementTests: XCTestCase {
    private let plan = GameControlPlan(source: .scripts, buttons: [
        .init(id: "rgss:C", key: .enter, label: "OK", role: .confirm, slot: .center, uses: 100),
        .init(id: "rgss:B", key: .escape, label: "Atrás", role: .cancel, slot: .ring, uses: 90),
        .init(id: "rgss:A", key: .leftShift, label: "Correr", role: .run, slot: .ring, uses: 40),
        .init(id: "rgss:Z", key: .d, label: "Objeto", role: .item, slot: .ring, uses: 20),
        .init(id: "rgss:X", key: .a, label: "A", role: nil, slot: .ring, uses: 18),
        .init(id: "rgss:Y", key: .s, label: "S", role: nil, slot: .ring, uses: 18),
        .init(id: "rgss:CTRL", key: .leftControl, label: "Ctrl", role: nil, slot: .extra, uses: 6),
        .init(id: "rgss:R", key: .w, label: "R/W", role: nil, slot: .extra, uses: 4),
        .init(id: "rgss:L", key: .q, label: "L/Q", role: nil, slot: .extra, uses: 3)
    ])

    private func frames(_ arrangement: IOSControlArrangement) -> [UUID: CGRect] {
        arrangement.placements.mapValues(\.frame)
    }

    /// Distance between two controls: round ones by their circle, wide ones
    /// by their frame.
    private func gap(_ a: IOSControlArrangement.Placement, _ b: IOSControlArrangement.Placement) -> CGFloat {
        func core(_ placement: IOSControlArrangement.Placement) -> (CGRect, CGFloat) {
            let isRound = placement.width == nil
            return (isRound ? CGRect(origin: placement.center, size: .zero) : placement.frame, isRound ? placement.size / 2 : 0)
        }
        let (first, firstRadius) = core(a), (second, secondRadius) = core(b)
        let dx = max(0, first.minX - second.maxX, second.minX - first.maxX)
        let dy = max(0, first.minY - second.maxY, second.minY - first.maxY)
        return hypot(dx, dy) - firstRadius - secondRadius
    }

    /// Every control on screen, none over the image, none over another.
    private func assertClean(_ layout: IOSControlLayout, _ context: IOSControlArrangementContext,
                             file: StaticString = #filePath, line: UInt = #line) -> IOSControlArrangement {
        let arrangement = IOSControlArranger.arrange(layout.visibleElements, context: context)
        var placements = Array(arrangement.placements.values)
        XCTAssertEqual(placements.count, layout.visibleElements.count, file: file, line: line)
        // The console's own buttons follow the same rules.
        placements.append(arrangement.pause)
        let screen = CGRect(origin: .zero, size: context.container)
        let game = IOSControlArrangement.Placement(center: CGPoint(x: arrangement.gameFrame.midX, y: arrangement.gameFrame.midY),
                                                   size: arrangement.gameFrame.height, width: arrangement.gameFrame.width)
        for (index, placement) in placements.enumerated() {
            XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(placement.frame), "\(placement) off screen",
                          file: file, line: line)
            XCTAssertGreaterThanOrEqual(gap(placement, game), -0.5, "a control covers the game image", file: file, line: line)
            for other in placements[(index + 1)...] {
                XCTAssertGreaterThanOrEqual(gap(placement, other), -0.5, "controls overlap: \(placement) \(other)",
                                            file: file, line: line)
            }
        }
        return arrangement
    }

    func testPhoneLandscapeKeepsA43GameFullSizeWithControlsBesideIt() throws {
        let layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: .phoneLandscape, plan: plan)
        XCTAssertEqual(layout.arrangement, .automatic)
        let context = IOSControlArrangementContext.nominal(for: .phoneLandscape)
        let arrangement = assertClean(layout, context)
        XCTAssertEqual(arrangement.gameFrame.height, 402, accuracy: 0.5, "4:3 fits without shrinking")
        let okID = try XCTUnwrap(layout.elements.first { $0.slot == .center }?.id)
        let ok = try XCTUnwrap(arrangement.placements[okID])
        let back = try XCTUnwrap(arrangement.placements[layout.elements.first { $0.label == "Atrás" }!.id])
        XCTAssertGreaterThan(ok.size, back.size, "OK is the large button")
        XCTAssertLessThan(back.center.x, ok.center.x)
        XCTAssertGreaterThan(back.center.y, ok.center.y, "Atrás sits down-left of OK")
        for extra in layout.elements where extra.slot == .extra {
            XCTAssertLessThan(try XCTUnwrap(arrangement.placements[extra.id]).center.y, ok.center.y - ok.size / 2,
                              "less used buttons go above")
        }
        let stick = try XCTUnwrap(arrangement.placements[layout.elements.first { $0.kind == .directionalPad }!.id])
        XCTAssertLessThan(stick.center.x, arrangement.gameFrame.minX)
    }

    func testWideGameShrinksOnlyWithinTheLimitAndOverlaysBeyondIt() {
        let layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: .padLandscape, plan: plan)
        var context = IOSControlArrangementContext.nominal(for: .padLandscape)
        context.gameSize = CGSize(width: 960, height: 540)
        let arrangement = assertClean(layout, context)
        XCTAssertGreaterThan(arrangement.reservedInsets.leading, 0)
        XCTAssertGreaterThanOrEqual(arrangement.gameFrame.width, 1210 * 0.7)

        // An ultra-wide image would shrink too much: controls go over it.
        context.container = CGSize(width: 900, height: 400)
        context.gameSize = CGSize(width: 1280, height: 400)
        let overlay = IOSControlArranger.arrange(layout.visibleElements, context: context)
        XCTAssertEqual(overlay.reservedInsets.leading, 0)
        XCTAssertEqual(overlay.reservedInsets.trailing, 0)
    }

    func testPortraitPutsEveryControlBelowTheImage() throws {
        let layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: .phonePortrait,
                                             includeHostTurbo: true, plan: plan)
        let arrangement = assertClean(layout, IOSControlArrangementContext.nominal(for: .phonePortrait))
        for frame in frames(arrangement).values {
            XCTAssertGreaterThanOrEqual(frame.minY, arrangement.gameFrame.maxY)
        }
        XCTAssertGreaterThan(arrangement.reservedInsets.bottom, 0)
    }

    func testPauseFastForwardAndMagnifierKeepTheirPlaceOnEveryScreen() throws {
        for variant in IOSControlLayoutVariant.allCases {
            for framesGame in [false, true] {
                var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant,
                                                     includeHostTurbo: true, plan: plan)
                for kind in IOSControlElementKind.hostButtons { layout.setHostButton(kind, visible: true) }
                var context = IOSControlArrangementContext.nominal(for: variant)
                context.framesGame = framesGame
                let arrangement = assertClean(layout, context)
                XCTAssertGreaterThan(arrangement.pause.center.x, context.container.width / 2, "Pausa goes on the right")
                XCTAssertGreaterThanOrEqual(arrangement.pause.size, 44)
                let turbo = try XCTUnwrap(arrangement.placements[layout.elements.first { $0.kind == .hostTurbo }!.id])
                // Held like a book they share the page the image leaves free.
                let page = variant == .book ? try XCTUnwrap(context.fold).panes(in: context.container).second
                    : CGRect(origin: .zero, size: context.container)
                XCTAssertGreaterThan(turbo.center.x, page.minX)
                XCTAssertLessThan(turbo.center.x, page.midX, "×2 goes on the left")
            }
        }
    }

    func testGamesWithVeryManyKeysKeepEveryButtonApart() throws {
        let keys: [GameKeyboardKey] = [.a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m, .n]
        for count in [7, 9, 11, 14] {
            var many = plan
            many.buttons = many.buttons.filter { $0.slot != .extra } + keys.prefix(count).map {
                .init(id: "key:\($0)", key: $0, label: "\($0)", role: nil, slot: .extra, uses: 1)
            }
            for variant in IOSControlLayoutVariant.allCases {
                for side in [IOSSensorHousingSide.none, .leading, .trailing] {
                    var context = IOSControlArrangementContext.nominal(for: variant)
                    context.framesGame = true
                    if variant == .phoneLandscape { context.sensorHousing = side }
                    var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: variant,
                                                         includeHostTurbo: true, plan: many)
                    layout.setHostButton(.hostMagnifier, visible: true)
                    // With more keys than FGplay ever gives a game on its own
                    // there may be no room left beside the image.
                    layout.setHostButton(.hostKeyboard, visible: count <= GameControlAnalyzer.Limits().maximumExtraButtons)
                    _ = assertClean(layout, context)
                }
            }
        }
    }

    func testEveryButtonColorAndOpacityThePlayerPicksShows() {
        var look = AppAppearancePreferences.default
        let ground = IOSControlGround(isClearOfGame: true)
        let button = IOSControlElement(kind: .button, label: "S", key: .s, center: .init(x: 0.5, y: 0.5), size: 58)
        XCTAssertEqual(look.consoleFace(.main), .main)
        XCTAssertEqual(look.consoleOpacity(button, on: ground), 1)

        // Only the symbols: each button keeps its own colour.
        look.touchControlColor = AppRGBAColor(red: 1, green: 0, blue: 0)
        XCTAssertEqual(look.consoleFace(.main).colors.top, FGConsoleFace.main.colors.top)
        XCTAssertEqual(look.consoleFace(.main).colors.text, 0xFF0000)
        // Only the fill, see-through: the words stay readable on it.
        look.touchControlColor = .white
        look.touchControlFillColor = AppRGBAColor(red: 1, green: 1, blue: 0.6, alpha: 0.5)
        XCTAssertEqual(look.consoleFace(.dark).fillOpacity, 0.5)
        XCTAssertLessThan(look.consoleFace(.dark).colors.text.fgLuminance, 0.3)
        // Plain black is a colour too, not "the style's own".
        look.touchControlFillColor = AppRGBAColor.black.chosen
        XCTAssertTrue(look.paintsControls)
        XCTAssertLessThan(look.consoleFace(.main).colors.top.fgLuminance, 0.1)

        var last = 1.1
        for opacity in [0.78, 0.6, 0.4, 0.2] {
            look.touchControlOpacity = opacity
            let shown = look.consoleOpacity(button, on: ground)
            XCTAssertLessThan(shown, last)
            last = shown
        }
        XCTAssertTrue(AppControlSkin.round.takesPlayerColors)
    }

    func testConsoleSceneKeepsPauseOffAPlayersOwnButtons() throws {
        // A button the player left exactly where Pausa goes.
        let context = IOSControlArrangementContext.nominal(for: .phonePortrait)
        var layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: .phonePortrait, plan: plan)
        let wanted = IOSControlArranger.arrange(layout.visibleElements, context: context).pause.center
        layout.arrangement = .custom
        for index in layout.elements.indices { layout.elements[index].center = .init(x: 0.5, y: 0.9) }
        layout.elements[1].center = .init(x: wanted.x / context.container.width, y: wanted.y / context.container.height)
        let scene = IOSControlScene.make(layout: layout, context: context, pauseName: "Pausa", fastForwardName: "×2")
        for element in scene.elements {
            XCTAssertFalse(IOSControlPlacementResolver.frame(for: element, in: context.container).intersects(scene.pause), element.label)
        }
        XCTAssertTrue(CGRect(origin: .zero, size: context.container).contains(scene.pause))
        if let legend = scene.pauseLegend { XCTAssertFalse(scene.picture.contains(legend)) }
    }

    func testUnsafeStripsAreUsedForControlsNotForTheImage() {
        let layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: .phoneLandscape, plan: plan)
        let full = IOSControlArrangementContext.nominal(for: .phoneLandscape)
        // The player's container leaves out the 62 pt notch strips.
        var inner = full
        inner.container = CGSize(width: full.container.width - 124, height: full.container.height - 21)
        inner.safeArea = EdgeInsets()
        inner.screenInsets = EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)
        let outer = IOSControlArranger.arrange(layout.visibleElements, context: full)
        let shifted = IOSControlArranger.arrange(layout.visibleElements, context: inner)
        XCTAssertEqual(shifted.gameFrame.minX, outer.gameFrame.minX - 62, accuracy: 0.01)
        XCTAssertEqual(shifted.reservedInsets.leading, outer.reservedInsets.leading, accuracy: 0.01)
        for (id, placement) in outer.placements {
            XCTAssertEqual(shifted.placements[id]?.center.x ?? 0, placement.center.x - 62, accuracy: 0.01)
        }
    }

    func testControlsClearTheCameraHousingAndTheImageKeepsItsSize() throws {
        let layout = IOSControlLayout.preset(for: .init(genericXP: .ruby18), variant: .phoneLandscape, plan: plan)
        let plain = IOSControlArranger.arrange(layout.visibleElements,
                                               context: .nominal(for: .phoneLandscape))
        for side in [IOSSensorHousingSide.leading, .trailing] {
            var context = IOSControlArrangementContext.nominal(for: .phoneLandscape)
            context.sensorHousing = side
            let arrangement = assertClean(layout, context)
            let housing = try XCTUnwrap(IOSControlArranger.sensorHousingZone(
                in: context.container, safeArea: context.safeArea, side: side, gap: 6))
            for (id, placement) in arrangement.placements {
                XCTAssertTrue(IOSControlArranger.clears(placement, housing), "\(id) over the camera")
            }
            // Only the controls in the housing's way move, so the image keeps
            // nearly all its size and never reaches past where it was.
            XCTAssertGreaterThanOrEqual(arrangement.gameFrame.height, plain.gameFrame.height * 0.95)
            XCTAssertGreaterThanOrEqual(arrangement.gameFrame.minX, plain.gameFrame.minX - 0.5)
            XCTAssertLessThanOrEqual(arrangement.gameFrame.maxX, plain.gameFrame.maxX + 0.5)
        }
        // Without a camera side nothing changes, and the image uses the whole
        // height.
        XCTAssertEqual(plain.gameFrame.height, 402, accuracy: 0.5)
        var unknown = IOSControlArrangementContext.nominal(for: .phoneLandscape)
        unknown.sensorHousing = .none
        XCTAssertEqual(IOSControlArranger.arrange(layout.visibleElements, context: unknown).placements.mapValues(\.center),
                       plain.placements.mapValues(\.center))
    }

    func testCameraSideFollowsTheInterfaceOrientation() {
        XCTAssertEqual(IOSSensorHousingSide.of(.landscapeRight, isPad: false), .leading)
        XCTAssertEqual(IOSSensorHousingSide.of(.landscapeLeft, isPad: false), .trailing)
        XCTAssertEqual(IOSSensorHousingSide.of(.portrait, isPad: false), .none)
        XCTAssertEqual(IOSSensorHousingSide.of(.landscapeRight, isPad: true), .none)
    }

    func testAutomaticLayoutFollowsThePlanAndBecomesCustomWhenEdited() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-AutoLayout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = IOSControlLayoutStore(gameID: UUID(), profile: .init(genericXP: .ruby18),
                                          variant: .phoneLandscape, rootURL: root)
        XCTAssertEqual(store.layout.arrangement, .automatic)
        XCTAssertNil(store.controlPlan)

        store.applyAnalyzedPlan(plan)
        XCTAssertEqual(store.layout.elements.filter { $0.kind == .button }.compactMap(\.key),
                       [.returnKey, .escape, .shift, .d, .a, .s, .control, .w, .q])
        let okID = store.layout.elements.first { $0.slot == .center }?.id

        // Fast-forward on and off keeps it automatic, and the ids stable.
        try store.setHostTurboVisible(true)
        XCTAssertEqual(store.layout.arrangement, .automatic)
        let reloaded = IOSControlLayoutStore(gameID: store.gameID, profile: .init(genericXP: .ruby18),
                                             variant: .phoneLandscape, rootURL: root)
        XCTAssertEqual(reloaded.controlPlan, plan, "the plan is cached")
        XCTAssertTrue(reloaded.layout.hasHostTurbo)
        XCTAssertEqual(reloaded.layout.elements.first { $0.slot == .center }?.id, okID)

        // Adding a button makes it the player's own; a new plan leaves it.
        var edited = reloaded.layout
        edited.elements.append(IOSControlElement(kind: .button, label: "Mapa", key: .m,
                                                 center: .init(x: 0.5, y: 0.5), size: 50))
        try reloaded.save(edited)
        XCTAssertEqual(reloaded.layout.arrangement, .custom)
        var newer = plan
        newer.buttons.removeLast()
        reloaded.applyAnalyzedPlan(newer)
        XCTAssertTrue(reloaded.layout.elements.contains { $0.key == .q })
        try reloaded.reset()
        XCTAssertEqual(reloaded.layout.arrangement, .automatic)
        XCTAssertFalse(reloaded.layout.elements.contains { $0.key == .q })
        XCTAssertFalse(reloaded.layout.elements.contains { $0.key == .m })
    }

    func testLayoutsSavedByOlderBuildsMoveOntoAutomaticPlacement() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FGplay-LegacyLayout-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // A build-120 file: schema 5, no `arrangement`, a key the player added.
        var old = IOSControlLayout.handPickedPreset(for: .pokemonZ, variant: .phoneLandscape)
        old.elements.append(IOSControlElement(kind: .button, label: "Mapa", key: .m,
                                              center: .init(x: 0.5, y: 0.5), size: 60))
        old.setMovementMode(.directionalPad)
        old.usesEightWayMovement = false
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        fields["arrangement"] = nil
        let bytes = try JSONSerialization.data(withJSONObject: fields)
        let url = root.appendingPathComponent("phoneLandscape.json")
        try bytes.write(to: url)

        let store = IOSControlLayoutStore(gameID: UUID(), profile: .pokemonZ, variant: .phoneLandscape,
                                          rootURL: root, plan: plan)
        XCTAssertEqual(store.layout.arrangement, .automatic)
        XCTAssertEqual(store.layout.movementMode, .directionalPad)
        XCTAssertFalse(store.layout.usesEightWayMovement)
        XCTAssertEqual(store.layout.elements.first { $0.slot == .center }?.label, "OK")
        XCTAssertEqual(store.layout.elements.first { $0.key == .m }?.slot, .extra, "the player's own key stays")
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("phoneLandscape.pre-automatic-backup.json")),
                       bytes)

        let reopened = IOSControlLayoutStore(gameID: store.gameID, profile: .pokemonZ, variant: .phoneLandscape,
                                             rootURL: root, plan: plan)
        XCTAssertEqual(reopened.layout, store.layout, "moved once, then stable")
        XCTAssertNotNil(reopened.layout.elements.first { $0.key == .m })
    }

    func testCertifiedGamesFollowTheirControlsScript() {
        let buttons: [GameControlPlan.Button] = [
            .init(id: "rgss:C", key: .enter, label: "OK", role: .confirm, slot: .center, uses: 1),
            .init(id: "rgss:B", key: .escape, label: "Atrás", role: .cancel, slot: .ring, uses: 1),
            .init(id: "rgss:A", key: .leftShift, label: "Menú", role: .menu, slot: .ring, uses: 1),
            .init(id: "rgss:ALT", key: .leftAlt, label: "Alt", role: nil, slot: .extra, uses: 1)
        ]
        // Read from the game: its buttons and its names, nothing more.
        let read = IOSControlLayout.preset(for: GameRuntimeRecipe(.pokemonRelict), variant: .phoneLandscape,
                                           plan: GameControlPlan(source: .scripts, buttons: buttons))
        XCTAssertEqual(Set(read.elements.compactMap(\.key)), [.returnKey, .escape, .shift, .alt])
        XCTAssertEqual(read.elements.first { $0.key == .alt }?.label, "Alt")

        // Unreadable: the engine defaults keep every hand-picked key and word.
        let unread = IOSControlLayout.preset(for: GameRuntimeRecipe(.pokemonRelict), variant: .phoneLandscape,
                                             plan: GameControlPlan(source: .defaults, buttons: buttons))
        let keys = Set(unread.elements.compactMap(\.key))
        XCTAssertTrue(keys.isSuperset(of: [.shift, .a, .s, .d, .q, .w, .alt]))
        XCTAssertEqual(unread.elements.first { $0.key == .shift }?.label, "Menú", "the code's job wins")
        XCTAssertEqual(unread.elements.first { $0.key == .alt }?.label, "Turbo", "the profile's word is kept")
    }
}
