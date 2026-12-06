require "yast"
require "fileutils"

module CFA
  # Debian port: NTP servers of systemd-timesyncd, Debian's default time
  # synchronization service, with the interface of {ChronyConf} that YaST uses.
  #
  # YaST writes its own drop-in file, /etc/systemd/timesyncd.conf.d/50-yast.conf:
  #
  #   [Time]
  #   NTP=                 <- only when the DHCP servers are ignored ("static")
  #   NTP=server1 server2
  #
  # timesyncd reads the drop-ins of /etc and /run sorted by file name, after
  # /etc/systemd/timesyncd.conf. The servers received by DHCP are written by the
  # dhclient hook of timesyncd to /run/systemd/timesyncd.conf.d/01-dhclient.conf:
  # an empty "NTP=" in our file (read later) drops them. When no server is set at
  # all, timesyncd uses FallbackNTP (the Debian pool).
  #
  # timesyncd does not distinguish pools from servers and has no per-server
  # options (iburst, offline...): every source is kept as a pool without options.
  class TimesyncdConf
    include Yast::Logger

    MAIN_PATH = "/etc/systemd/timesyncd.conf".freeze
    DROPIN_DIR = "/etc/systemd/timesyncd.conf.d".freeze
    PATH = "#{DROPIN_DIR}/50-yast.conf".freeze

    # @return [Boolean] whether the servers received by DHCP are ignored
    attr_accessor :static

    # @param root [String] root of the system (for tests)
    def initialize(root: "/")
      @root = root
      @sources = []
      @static = false
    end

    # Reads the servers from the YaST drop-in, or from the configuration of the
    # system when YaST has not written it yet
    def load
      @sources = []
      @static = false
      if ::File.exist?(target(PATH))
        parse(target(PATH)) { |values| values.empty? ? (@static = true; @sources = []) : add_all(values) }
      else
        files = [target(MAIN_PATH)] + Dir.glob(target("#{DROPIN_DIR}/*.conf")).sort
        files.select { |f| ::File.file?(f) }.each do |file|
          parse(file) { |values| values.empty? ? @sources = [] : add_all(values) }
        end
      end
      log.info "timesyncd: servers #{@sources.inspect}, static: #{@static}"
      self
    end

    # Writes the YaST drop-in (removed when it would change nothing)
    def save
      path = target(PATH)
      if @sources.empty? && !@static
        ::File.delete(path) if ::File.exist?(path)
        return
      end

      lines = ["# Written by YaST (NTP Configuration): NTP servers of systemd-timesyncd.",
               "# See timesyncd.conf(5).", "[Time]"]
      lines << "NTP=" if @static
      lines << "NTP=#{@sources.join(" ")}" unless @sources.empty?
      ::FileUtils.mkdir_p(::File.dirname(path))
      ::File.write(path, lines.join("\n") + "\n")
      ::File.chmod(0o644, path)
    end

    # @return [Hash<String, Hash>] sources (address => options, always empty)
    def pools
      @sources.each_with_object({}) { |s, h| h[s] = {} }
    end

    # timesyncd has no servers different from the pools
    # @return [Hash]
    def servers
      {}
    end

    def add_pool(address, _options = :default)
      @sources << address unless address.to_s.empty? || @sources.include?(address)
    end
    alias_method :add_server, :add_pool

    def modify_pool(original_address, new_address, _options)
      index = @sources.index(original_address)
      return add_pool(new_address) unless index

      @sources[index] = new_address
      @sources.uniq!
    end

    def delete_pool(address)
      @sources.delete(address)
    end
    alias_method :delete_server, :delete_pool

    # @return [Hash] no option for timesyncd
    def default_pool_options
      {}
    end

    def clear_pools
      @sources = []
    end
    alias_method :clear_servers, :clear_pools
    alias_method :clear_sources, :clear_pools

    # timesyncd cannot use the hardware clock as a source
    def hardware_clock?
      false
    end

  private

    def target(path)
      ::File.join(@root, path)
    end

    def add_all(values)
      values.each { |v| add_pool(v) }
    end

    # Yields the values of every NTP= line of the [Time] section
    def parse(file)
      section = nil
      ::File.readlines(file).each do |line|
        line = line.strip
        next if line.empty? || line.start_with?("#", ";")

        if line.start_with?("[")
          section = line
          next
        end
        next unless section == "[Time]"

        key, value = line.split("=", 2)
        yield value.to_s.split if key.strip == "NTP"
      end
    rescue SystemCallError => e
      log.warn "timesyncd: cannot read #{file}: #{e.message}"
    end
  end
end
