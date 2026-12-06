require "socket"
require "yast"

module Y2NtpClient
  # Debian port: minimal SNTP client (RFC 4330) used to test a server and to
  # set the clock once. On SUSE, YaST runs "chronyd -q" for that; Debian's
  # default time service is systemd-timesyncd, which has no one-shot mode.
  module Sntp
    extend Yast::Logger

    NTP_PORT = 123
    # seconds between 1900-01-01 (NTP epoch) and 1970-01-01 (Unix epoch)
    NTP_UNIX_DELTA = 2_208_988_800

    FAMILIES = { 4 => Socket::AF_INET, 6 => Socket::AF_INET6 }.freeze

    # Offset between the clock of the server and the local clock
    #
    # @param server [String] host name or address
    # @param ip_version [Integer, nil] 4, 6 or nil for any
    # @param timeout [Numeric] seconds to wait for each address
    # @return [Float, nil] offset in seconds (server - local), nil when no answer
    def self.offset(server, ip_version: nil, timeout: 5)
      addresses(server, ip_version).each do |addr|
        offset = query(addr, timeout)
        return offset if offset
      end
      nil
    end

    # @return [Array<Addrinfo>]
    def self.addresses(server, ip_version)
      family = FAMILIES.fetch(ip_version, Socket::AF_UNSPEC)
      Addrinfo.getaddrinfo(server, NTP_PORT, family, :DGRAM)
    rescue SocketError => e
      log.info "SNTP: cannot resolve #{server}: #{e.message}"
      []
    end

    # @return [Float, nil] offset given by one address
    def self.query(addr, timeout)
      socket = Socket.new(addr.afamily, Socket::SOCK_DGRAM)
      # LI = 0, version 4, mode 3 (client)
      request = [0x23].pack("C") + ("\0" * 47)
      sent = Time.now.to_f
      socket.send(request, 0, addr)
      return nil unless IO.select([socket], nil, nil, timeout)

      data = socket.recv(512)
      received = Time.now.to_f
      parse(data, sent, received)
    rescue SystemCallError, IOError => e
      log.info "SNTP: no answer from #{addr.inspect_sockaddr}: #{e.message}"
      nil
    ensure
      socket&.close
    end

    # @return [Float, nil] offset, nil for an invalid answer
    def self.parse(data, sent, received)
      return nil if data.nil? || data.bytesize < 48

      first, stratum = data.unpack("CC")
      mode = first & 0x07
      leap = first >> 6
      # a server answers with mode 4; stratum 0 is a "kiss-o'-death"; leap 3 = not synchronized
      return nil unless mode == 4 && stratum.between?(1, 15) && leap != 3

      server_received = timestamp(data, 32)
      server_sent = timestamp(data, 40)
      ((server_received - sent) + (server_sent - received)) / 2
    end

    def self.timestamp(data, pos)
      seconds, fraction = data.byteslice(pos, 8).unpack("NN")
      seconds - NTP_UNIX_DELTA + (fraction / 4_294_967_296.0)
    end
    private_class_method :addresses, :query, :timestamp
  end
end
