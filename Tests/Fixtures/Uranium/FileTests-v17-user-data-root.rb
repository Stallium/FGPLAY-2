# Behavioral fixture for uranium_user_data_save_root_v1.
module System
  def self.data_directory
    "/host/UserData"
  end
end

module RTP
  @@folder = nil

  def self.getSaveFolder
    "./Pokemon Uranium"
  end

  class << self
    alias rpgmr_uranium_get_save_folder_without_user_data getSaveFolder

    def getSaveFolder
      if defined?(System) && System.respond_to?(:data_directory)
        root = System.data_directory.to_s
        if root != ""
          @@folder = root
          return @@folder
        end
      end
      rpgmr_uranium_get_save_folder_without_user_data
    end
  end

  def self.getSaveFileName(file_name)
    getSaveFolder.gsub(/[\/\\]$/, "") + "/" + file_name
  end
end

raise "Uranium did not use host UserData" unless RTP.getSaveFolder == "/host/UserData"
raise "restored save path diverged" unless RTP.getSaveFileName("Uranium.rxdata") ==
                                          "/host/UserData/Uranium.rxdata"

puts "uranium-user-data-save-root-fixture: PASS"
