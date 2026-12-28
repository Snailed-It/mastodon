# frozen_string_literal: true

require 'rails_helper'

RSpec.describe SpamServerCheck do
  subject { described_class.new(domain).reason }

  let(:domain) { 'farm.example' }
  let(:software) { 'mastodon' }
  let(:open_registrations) { false }
  let(:users) { 637 }
  let(:posts) { 4 }
  let(:nodeinfo_href) { "https://#{domain}/nodeinfo/2.0" }
  let(:nodeinfo) do
    {
      version: '2.0',
      software: { name: software, version: '4.7.3' },
      protocols: ['activitypub'],
      usage: { users: { total: users, activeMonth: users }, localPosts: posts },
      openRegistrations: open_registrations,
    }
  end

  before do
    stub_request(:get, "https://#{domain}/.well-known/nodeinfo")
      .to_return(body: { links: [{ rel: 'http://nodeinfo.diaspora.software/ns/schema/2.0', href: nodeinfo_href }] }.to_json, headers: { 'Content-Type' => 'application/json' })
    stub_request(:get, "https://#{domain}/nodeinfo/2.0")
      .to_return(body: nodeinfo.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  context 'when the server looks like an account farm' do
    it 'returns the reason, and caches it' do
      expect(subject).to eq 'server looks like an account farm (mastodon, closed sign-ups, 637 users, 4 posts)'
      expect(described_class.new(domain).reason).to eq subject
      expect(a_request(:get, "https://#{domain}/nodeinfo/2.0")).to have_been_made.once
    end
  end

  context 'when the server has more posts than users' do
    let(:posts) { 5000 }

    it { is_expected.to be_nil }
  end

  context 'when the server has open registrations' do
    let(:open_registrations) { true }

    it { is_expected.to be_nil }
  end

  context 'when the server has fewer users than REMOTE_SPAM_SERVER_MIN_USERS' do
    let(:users) { 99 }
    let(:posts) { 0 }

    it { is_expected.to be_nil }
  end

  context 'when the server does not run Mastodon' do
    let(:software) { 'lemmy' }

    it { is_expected.to be_nil }
  end

  context 'when the nodeinfo document is on another host' do
    let(:nodeinfo_href) { 'https://elsewhere.example/nodeinfo/2.0' }

    it { is_expected.to be_nil }
  end

  context 'when the server does not answer' do
    before { stub_request(:get, "https://#{domain}/.well-known/nodeinfo").to_timeout }

    it { is_expected.to be_nil }
  end

  context 'when the server returns invalid JSON' do
    before { stub_request(:get, "https://#{domain}/nodeinfo/2.0").to_return(body: 'not json') }

    it { is_expected.to be_nil }
  end

  context 'when the check is turned off' do
    around { |example| ClimateControl.modify(REMOTE_SPAM_SERVER_MIN_USERS: '0') { example.run } }

    it 'returns nil without making requests' do
      expect(subject).to be_nil
      expect(a_request(:get, "https://#{domain}/.well-known/nodeinfo")).to_not have_been_made
    end
  end
end
