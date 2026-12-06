module Y2NtpClient
  # Debian port: Debian uses systemd-timesyncd instead of chrony
  #
  # @return [Boolean] whether the system is Debian
  def self.debian?
    ::File.exist?("/etc/debian_version")
  end
end
