# frozen_string_literal: true

# Detects servers that look like account farms: they run Mastodon, have closed
# sign-ups, and report at least REMOTE_SPAM_SERVER_MIN_USERS users but fewer
# posts than users (e.g. hundreds of accounts that only exist to follow people,
# plus a handful that post spam). Set REMOTE_SPAM_SERVER_MIN_USERS to 0 to turn
# the check off.
#
# Only Mastodon servers are checked: on Lemmy or PeerTube, for instance, most
# accounts never post, so a server with more users than posts is normal there.
class SpamServerCheck
  SOFTWARE = %w(mastodon).freeze
  NODEINFO_SCHEMA = %r{\Ahttps?://nodeinfo\.diaspora\.software/ns/schema/2\.[01]\z}
  CACHE_TTL = 12.hours
  ERROR_CACHE_TTL = 1.hour

  def self.min_users
    ENV.fetch('REMOTE_SPAM_SERVER_MIN_USERS', 100).to_i
  end

  def initialize(domain)
    @domain = domain
  end

  # @return [String, nil] why the server looks like an account farm, or nil
  def reason
    return if self.class.min_users <= 0 || @domain.blank?

    cache_key = "spam_server_check:#{@domain}"
    cached = Rails.cache.read(cache_key)
    return cached.presence unless cached.nil?

    result, ttl = evaluate
    Rails.cache.write(cache_key, result || '', expires_in: ttl)
    result
  end

  private

  def evaluate
    nodeinfo = fetch_nodeinfo
    return [nil, CACHE_TTL] if nodeinfo.nil?

    software = nodeinfo.dig('software', 'name').to_s.downcase
    users = nodeinfo.dig('usage', 'users', 'total')
    posts = nodeinfo.dig('usage', 'localPosts')

    return [nil, CACHE_TTL] unless SOFTWARE.include?(software) && nodeinfo['openRegistrations'] == false
    return [nil, CACHE_TTL] unless users.is_a?(Integer) && posts.is_a?(Integer)
    return [nil, CACHE_TTL] unless users >= self.class.min_users && posts < users

    ["server looks like an account farm (#{software}, closed sign-ups, #{users} users, #{posts} posts)", CACHE_TTL]
  rescue Mastodon::Error, *Mastodon::HTTP_CONNECTION_ERRORS, Addressable::URI::InvalidURIError, JSON::ParserError => e
    Rails.logger.debug { "Spam server check for #{@domain} failed: #{e.message}" }
    [nil, ERROR_CACHE_TTL]
  end

  def fetch_nodeinfo
    index = fetch_json("https://#{@domain}/.well-known/nodeinfo")
    links = index.is_a?(Hash) ? Array(index['links']) : []
    href = links.rfind { |link| link.is_a?(Hash) && NODEINFO_SCHEMA.match?(link['rel'].to_s) }&.dig('href')
    return if href.blank?

    # The nodeinfo document has to be served by the server being checked
    return unless Addressable::URI.parse(href).normalized_host == @domain

    document = fetch_json(href)
    document.is_a?(Hash) ? document : nil
  end

  def fetch_json(url)
    Request.new(:get, url).add_headers('Accept' => 'application/json').perform do |res|
      res.code == 200 ? JSON.parse(res.body_with_limit) : nil
    end
  end
end
