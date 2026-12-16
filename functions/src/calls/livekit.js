/**
 * Everything the server does with LiveKit, behind one small object, so the
 * call logic doesn't depend on it (tests pass a fake) and a self-hosted
 * server is only a different URL. Uses only the open-source API: tokens,
 * rooms and signed webhooks.
 */
const {
  AccessToken, RoomServiceClient, WebhookReceiver, TrackSource,
} = require('livekit-server-sdk');
const {
  TOKEN_TTL_SECONDS, ROOM_EMPTY_TIMEOUT_SECONDS, ROOM_DEPARTURE_TIMEOUT_SECONDS, PUBLISH_SOURCES,
} = require('./constants');

const SOURCES = {
  microphone: TrackSource.MICROPHONE,
  camera: TrackSource.CAMERA,
  screen_share: TrackSource.SCREEN_SHARE,
  screen_share_audio: TrackSource.SCREEN_SHARE_AUDIO,
};

/**
 * [url]: the project's wss:// address (the app connects to it; the server
 * talks to the same host over https).
 */
function liveKit({ url, apiKey, apiSecret }) {
  if (!url || !apiKey || !apiSecret) throw new Error('LiveKit is not configured');
  const host = url.replace(/^ws(s?):\/\//, 'http$1://');
  const rooms = new RoomServiceClient(host, apiKey, apiSecret);
  const receiver = new WebhookReceiver(apiKey, apiSecret);

  return {
    url,

    /** A join token for [uid], valid for [room] only, for a [callType] call. */
    async token(uid, room, { name = '', callType = 'audio' } = {}) {
      const at = new AccessToken(apiKey, apiSecret, { identity: uid, name, ttl: TOKEN_TTL_SECONDS });
      at.addGrant({
        roomJoin: true,
        room,
        canPublish: true,
        canSubscribe: true,
        canPublishData: false,
        canPublishSources: (PUBLISH_SOURCES[callType] || []).map((s) => SOURCES[s]),
      });
      return at.toJwt();
    },

    /** The call's room: two people at most, closed soon after it empties. */
    createRoom(name) {
      return rooms.createRoom({
        name,
        maxParticipants: 2,
        emptyTimeout: ROOM_EMPTY_TIMEOUT_SECONDS,
        departureTimeout: ROOM_DEPARTURE_TIMEOUT_SECONDS,
      });
    },

    /** Closes the room, disconnecting anyone still in it (gone is fine). */
    async deleteRoom(name) {
      try {
        await rooms.deleteRoom(name);
      } catch (e) {
        if (!/not.?found|404/i.test(String(e && (e.status || e.message)))) throw e;
      }
    },

    async roomExists(name) {
      return (await rooms.listRooms([name])).length > 0;
    },

    /** A webhook's event, if its signature is LiveKit's; throws otherwise. */
    receive(body, authorization) {
      return receiver.receive(body, authorization);
    },
  };
}

module.exports = { liveKit };
