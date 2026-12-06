#! /usr/bin/env rspec

# Debian port: NtpClient with systemd-timesyncd

require_relative "../test_helper"
require "tmpdir"

Yast.import "NtpClient"
Yast.import "Package"
Yast.import "Service"

describe Yast::NtpClient, debian: true do
  subject do
    cl = Yast::NtpClientClass.new
    cl.main
    cl
  end

  let(:root) { Dir.mktmpdir }
  let(:yast_file) { File.join(root, CFA::TimesyncdConf::PATH) }
  let(:conf) { CFA::TimesyncdConf.new(root: root) }

  before do
    allow(subject).to receive(:ntp_conf).and_return(conf)
    allow(subject).to receive(:Abort).and_return(false)
    allow(subject).to receive(:go_next).and_return(true)
    allow(subject).to receive(:progress?).and_return(false)
    allow(subject).to receive(:GetNtpServers)
    allow(subject).to receive(:GetCountryNames)
    allow(subject).to receive(:read_ad_address!)
    allow(Yast::Package).to receive(:CheckAndInstallPackagesInteractive).and_return(true)
    allow(Yast::Service).to receive(:Enabled).and_return(true)
    allow(Yast::SCR).to receive(:Execute).and_call_original
    allow(Yast::SCR).to receive(:Execute).with(path(".target.bash"), /timedatectl/)
    allow(Yast::Report).to receive(:Error)
    allow(subject).to receive(:chrony_installed?).and_return(false)
  end

  after { FileUtils.remove_entry(root) }

  it "manages systemd-timesyncd" do
    expect(subject.service_name).to eq("systemd-timesyncd")
    expect(subject.required_package).to eq("systemd-timesyncd")
    expect(subject.ntp_file).to eq("/etc/systemd/timesyncd.conf.d/50-yast.conf")
  end

  describe "#Read" do
    it "installs systemd-timesyncd if missing (not chrony)" do
      expect(Yast::Package).to receive(:CheckAndInstallPackagesInteractive)
        .with(["systemd-timesyncd"]).and_return(true)
      subject.Read
    end

    it "refuses to work when chrony is installed, without replacing it" do
      allow(subject).to receive(:chrony_installed?).and_return(true)
      expect(Yast::Report).to receive(:Error).with(/chrony is installed/)
      expect(Yast::Package).to_not receive(:CheckAndInstallPackagesInteractive)
      expect(subject.Read).to eq(false)
    end

    it "reads whether the service is enabled" do
      expect(Yast::Service).to receive(:Enabled).with("systemd-timesyncd").and_return(false)
      subject.Read
      expect(subject.run_service).to eq(false)
    end

    it "never uses a synchronization timer" do
      subject.Read
      expect(subject.synchronize_time).to eq(false)
    end

    it "reads the dynamic policy by default" do
      subject.Read
      expect(subject.ntp_policy).to eq("auto")
    end

    it "reads the static policy from the YaST drop-in" do
      FileUtils.mkdir_p(File.dirname(yast_file))
      File.write(yast_file, "[Time]\nNTP=\nNTP=ntp.example.com\n")
      subject.Read
      expect(subject.ntp_policy).to eq("")
      expect(subject.GetUsedNtpServers).to eq(["ntp.example.com"])
    end
  end

  describe "#Write" do
    before do
      allow(Yast::Service).to receive(:Restart).and_return(true)
      allow(Yast::Service).to receive(:Enable).and_return(true)
      allow(Yast::Service).to receive(:Disable).and_return(true)
      allow(Yast::Service).to receive(:Stop).and_return(true)
      subject.Read
    end

    it "writes the servers and the policy to the drop-in" do
      conf.add_pool("ntp.example.com")
      subject.ntp_policy = ""
      expect(subject.Write).to eq(true)
      expect(File.read(yast_file)).to include("NTP=\nNTP=ntp.example.com\n")
    end

    it "does not call netconfig nor write sysconfig" do
      expect(subject).to_not receive(:write_and_update_policy)
      expect(Yast::SCR).to_not receive(:Write).with(path(".sysconfig.network.config.NETCONFIG_NTP_POLICY"), anything)
      subject.Write
    end

    it "does not touch the synchronization timer" do
      expect(subject).to_not receive(:update_timer_settings)
      subject.Write
    end

    it "enables the synchronization with timedatectl and restarts timesyncd" do
      subject.run_service = true
      expect(Yast::SCR).to receive(:Execute).with(path(".target.bash"), "/usr/bin/timedatectl set-ntp true")
      expect(Yast::Service).to receive(:Restart).with("systemd-timesyncd").and_return(true)
      subject.Write
    end

    it "disables and stops timesyncd" do
      subject.run_service = false
      expect(Yast::SCR).to receive(:Execute).with(path(".target.bash"), "/usr/bin/timedatectl set-ntp false")
      expect(Yast::Service).to receive(:Disable).with("systemd-timesyncd").and_return(true)
      expect(Yast::Service).to receive(:Stop).with("systemd-timesyncd")
      subject.Write
    end

    it "never touches chrony" do
      subject.run_service = true
      expect(Yast::Service).to_not receive(:Enable).with(/chrony/)
      expect(Yast::Service).to_not receive(:Restart).with(/chrony/)
      subject.Write
    end
  end

  describe "#sync_once" do
    it "sets the clock from the SNTP answer" do
      allow(Y2NtpClient::Sntp).to receive(:offset).and_return(12.5)
      expect(Yast::SCR).to receive(:Execute)
        .with(path(".target.bash_output"), %r{\A/usr/bin/date --set=@\d+\.\d{3}\z})
        .and_return("exit" => 0, "stdout" => "", "stderr" => "")
      expect(subject.sync_once("ntp.example.com")).to eq(0)
    end

    it "returns an error code when the server does not answer" do
      allow(Y2NtpClient::Sntp).to receive(:offset).and_return(nil)
      expect(Yast::SCR).to_not receive(:Execute).with(path(".target.bash_output"), /date/)
      expect(subject.sync_once("ntp.example.com")).to eq(1)
    end
  end

  describe "#reachable_ntp_server?" do
    it "tests the server with SNTP, IPv4 then IPv6" do
      expect(Y2NtpClient::Sntp).to receive(:offset).with("ntp.example.com", ip_version: 4).and_return(nil)
      expect(Y2NtpClient::Sntp).to receive(:offset).with("ntp.example.com", ip_version: 6).and_return(0.1)
      expect(subject.reachable_ntp_server?("ntp.example.com")).to eq(true)
    end

    it "does not run chronyd" do
      allow(Y2NtpClient::Sntp).to receive(:offset).and_return(nil)
      expect(Yast::SCR).to_not receive(:Execute).with(anything, /chronyd/)
      expect(subject.reachable_ntp_server?("ntp.example.com")).to eq(false)
    end
  end

  describe "#DetectNtpServers" do
    it "does not use SLP (yast2-slp is SUSE only)" do
      expect(Yast).to_not receive(:import).with("SLPAPI")
      expect(subject.DetectNtpServers(:slp)).to eq([])
    end
  end
end
