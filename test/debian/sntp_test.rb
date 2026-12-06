#! /usr/bin/env rspec

# Debian port: SNTP client used instead of "chronyd -q"

require_relative "../test_helper"
require "y2ntp_client/sntp"

describe Y2NtpClient::Sntp do
  # NTP timestamp (bytes) of a Unix time
  def ntp_time(unix)
    seconds = unix.floor + described_class::NTP_UNIX_DELTA
    fraction = ((unix - unix.floor) * 4_294_967_296).to_i
    [seconds, fraction].pack("NN")
  end

  def answer(first: 0x24, stratum: 2, received:, sent:)
    [first, stratum].pack("CC") + ("\0" * 30) + ntp_time(received) + ntp_time(sent)
  end

  describe ".parse" do
    it "computes the offset of a server 10 s ahead" do
      data = answer(received: 1010.0, sent: 1010.1)
      expect(described_class.parse(data, 1000.0, 1000.1)).to be_within(0.001).of(10.0)
    end

    it "computes a negative offset" do
      data = answer(received: 995.0, sent: 995.0)
      expect(described_class.parse(data, 1000.0, 1000.0)).to be_within(0.001).of(-5.0)
    end

    it "rejects an answer that is not a server answer (mode 4)" do
      expect(described_class.parse(answer(first: 0x23, received: 1, sent: 1), 1.0, 1.0)).to be_nil
    end

    it "rejects a kiss-o'-death (stratum 0)" do
      expect(described_class.parse(answer(stratum: 0, received: 1, sent: 1), 1.0, 1.0)).to be_nil
    end

    it "rejects an unsynchronized server (leap indicator 3)" do
      expect(described_class.parse(answer(first: 0xE4, received: 1, sent: 1), 1.0, 1.0)).to be_nil
    end

    it "rejects a short answer" do
      expect(described_class.parse("\x24\x02", 1.0, 1.0)).to be_nil
      expect(described_class.parse(nil, 1.0, 1.0)).to be_nil
    end
  end

  describe ".offset" do
    it "returns nil when the name cannot be resolved" do
      allow(Addrinfo).to receive(:getaddrinfo).and_raise(SocketError, "unknown")
      expect(described_class.offset("no.such.host.invalid")).to be_nil
    end

    it "asks only IPv6 addresses for ip_version 6" do
      expect(Addrinfo).to receive(:getaddrinfo)
        .with("ntp.example.com", 123, Socket::AF_INET6, :DGRAM).and_return([])
      described_class.offset("ntp.example.com", ip_version: 6)
    end

    context "with a local fake server" do
      let(:server) { UDPSocket.new.tap { |s| s.bind("127.0.0.1", 0) } }
      let(:port) { server.addr[1] }

      after { server.close }

      it "queries the server and returns its offset" do
        allow(Addrinfo).to receive(:getaddrinfo)
          .and_return([Addrinfo.udp("127.0.0.1", port)])
        thread = Thread.new do
          request, client = server.recvfrom(48)
          now = Time.now.to_f + 30
          server.send(answer(received: now, sent: now), 0, client[3], client[1]) if request.getbyte(0) == 0x23
        end
        offset = described_class.offset("fake", timeout: 2)
        thread.join
        expect(offset).to be_within(1).of(30)
      end

      it "returns nil when the server does not answer" do
        allow(Addrinfo).to receive(:getaddrinfo)
          .and_return([Addrinfo.udp("127.0.0.1", port)])
        expect(described_class.offset("fake", timeout: 0.2)).to be_nil
      end
    end
  end
end
