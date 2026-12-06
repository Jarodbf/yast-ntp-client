#! /usr/bin/env rspec

# Debian port: NTP servers of systemd-timesyncd

require_relative "../test_helper"
require "tmpdir"
require "cfa/timesyncd_conf"

describe CFA::TimesyncdConf do
  subject(:conf) { described_class.new(root: root) }

  let(:root) { Dir.mktmpdir }
  let(:yast_file) { File.join(root, described_class::PATH) }
  let(:main_file) { File.join(root, described_class::MAIN_PATH) }

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  after { FileUtils.remove_entry(root) }

  describe "#load" do
    it "reads nothing on a default Debian system (only comments)" do
      write(main_file, "[Time]\n#NTP=\n#FallbackNTP=0.debian.pool.ntp.org\n")
      conf.load
      expect(conf.pools).to eq({})
      expect(conf.static).to eq(false)
    end

    it "reads the servers of the main file and of the other drop-ins, in order" do
      write(main_file, "[Time]\nNTP=a.example.com b.example.com\n")
      write(File.join(root, described_class::DROPIN_DIR, "10-site.conf"), "[Time]\nNTP=c.example.com\n")
      conf.load
      expect(conf.pools.keys).to eq(["a.example.com", "b.example.com", "c.example.com"])
    end

    it "honours an empty NTP= (reset of the list)" do
      write(main_file, "[Time]\nNTP=a.example.com\n")
      write(File.join(root, described_class::DROPIN_DIR, "10-site.conf"), "[Time]\nNTP=\nNTP=c.example.com\n")
      conf.load
      expect(conf.pools.keys).to eq(["c.example.com"])
    end

    it "ignores the keys of other sections and other keys" do
      write(main_file, "[Other]\nNTP=x\n[Time]\nFallbackNTP=f.example.com\nRootDistanceMaxSec=5\n")
      conf.load
      expect(conf.pools).to eq({})
    end

    it "reads only the YaST drop-in once it exists" do
      write(main_file, "[Time]\nNTP=a.example.com\n")
      write(yast_file, "[Time]\nNTP=y.example.com z.example.com\n")
      conf.load
      expect(conf.pools.keys).to eq(["y.example.com", "z.example.com"])
      expect(conf.static).to eq(false)
    end

    it "reads the static policy from the YaST drop-in" do
      write(yast_file, "[Time]\nNTP=\nNTP=y.example.com\n")
      conf.load
      expect(conf.static).to eq(true)
      expect(conf.pools.keys).to eq(["y.example.com"])
    end
  end

  describe "#save" do
    it "writes the servers in the YaST drop-in" do
      conf.add_pool("0.debian.pool.ntp.org")
      conf.add_server("ntp.example.com")
      conf.save
      expect(File.read(yast_file)).to include("[Time]\nNTP=0.debian.pool.ntp.org ntp.example.com\n")
      expect(File.read(yast_file)).to_not match(/^NTP=$/)
      expect(File.stat(yast_file).mode & 0o777).to eq(0o644)
    end

    it "resets the list first in static mode (DHCP servers ignored)" do
      conf.add_pool("ntp.example.com")
      conf.static = true
      conf.save
      expect(File.read(yast_file)).to include("[Time]\nNTP=\nNTP=ntp.example.com\n")
    end

    it "removes the drop-in when it would change nothing" do
      write(yast_file, "[Time]\nNTP=old.example.com\n")
      conf.load
      conf.clear_sources
      conf.save
      expect(File.exist?(yast_file)).to eq(false)
    end

    it "keeps an empty static list (only the fallback servers)" do
      conf.static = true
      conf.save
      expect(File.read(yast_file)).to match(/^NTP=$/)
    end

    it "reads back what it wrote" do
      conf.add_pool("a.example.com")
      conf.add_pool("b.example.com")
      conf.static = true
      conf.save
      read = described_class.new(root: root).load
      expect(read.pools.keys).to eq(["a.example.com", "b.example.com"])
      expect(read.static).to eq(true)
    end
  end

  describe "editing" do
    before do
      conf.add_pool("a.example.com")
      conf.add_pool("b.example.com")
    end

    it "does not add twice the same server, nor an empty one" do
      conf.add_pool("a.example.com")
      conf.add_pool("")
      expect(conf.pools.keys).to eq(["a.example.com", "b.example.com"])
    end

    it "modifies a server in place" do
      conf.modify_pool("a.example.com", "c.example.com", {})
      expect(conf.pools.keys).to eq(["c.example.com", "b.example.com"])
    end

    it "deletes a server" do
      conf.delete_pool("a.example.com")
      expect(conf.pools.keys).to eq(["b.example.com"])
    end

    it "has no servers apart from the pools, no options and no hardware clock" do
      expect(conf.servers).to eq({})
      expect(conf.pools.values).to all(eq({}))
      expect(conf.default_pool_options).to eq({})
      expect(conf.hardware_clock?).to eq(false)
    end
  end
end
