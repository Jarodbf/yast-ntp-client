#! /usr/bin/env rspec

# Debian port: screens of the NTP module with systemd-timesyncd

require_relative "../test_helper"

require "cwm/rspec"
require "y2ntp_client/widgets/main_widgets"
require "y2ntp_client/dialog/main"
require "y2ntp_client/dialog/pool"

describe Y2NtpClient::Widgets::NtpStart, debian: true do
  subject { described_class.new(double(replace: nil)) }

  include_examples "CWM::RadioButtons"

  it "does not offer the synchronization without daemon" do
    expect(subject.items.map(&:first)).to eq(["never", "boot"])
  end

  it "explains that systemd-timesyncd is used" do
    expect(subject.help).to include("systemd-timesyncd")
  end
end

describe Y2NtpClient::Widgets::PolicyCombo, debian: true do
  include_examples "CWM::ComboBox"

  it "offers only Static and Dynamic, not editable (no netconfig)" do
    allow(Yast::NtpClient).to receive(:ntp_policy).and_return("eth*")
    expect(subject.items.map(&:first)).to eq(["", "auto"])
    expect(subject.opt).to_not include(:editable)
  end

  it "does not refer to netconfig in the help" do
    expect(subject.help).to_not include("netconfig")
  end
end

describe Y2NtpClient::Dialog::Pool, debian: true do
  subject { described_class.new("ntp.example.com", {}) }

  it "has no iburst nor offline option (timesyncd has none)" do
    expect(subject.contents.to_s).to_not include("Iburst")
    expect(subject.contents.to_s).to_not include("Offline")
    expect(subject.options_widgets).to eq([])
  end
end

describe Y2NtpClient::Dialog::Main, debian: true do
  subject { described_class.new }

  let(:conf) { CFA::TimesyncdConf.new }

  before { allow(Yast::NtpClient).to receive(:ntp_conf).and_return(conf) }

  it "tells that the Debian servers are used when the list is empty" do
    expect(subject.hardware_clock_widgets.to_s).to include("debian.pool.ntp.org")
  end

  it "says nothing when the list has servers" do
    conf.add_pool("ntp.example.com")
    expect(subject.hardware_clock_widgets.to_s).to_not include("debian.pool.ntp.org")
  end
end
