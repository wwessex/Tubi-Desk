const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

const scripts = path.join(__dirname, '../src/TubiDesk.Windows/Browser');
const load = name => fs.readFileSync(path.join(scripts, name + '.js'), 'utf8');

function trailerAvailability({ badge, hidden = false, address, canonical } = {}) {
    const trailer = 'https://tubitv.com/en-gb/movies/480927/invasion-of-the-body-snatchers-trailer';
    const source = fs.readFileSync(path.join(__dirname, '../../Sources/TubiDesk/Resources/TrailerAvailability.js'), 'utf8');
    const document = {
        querySelector: selector => selector === 'link[rel="canonical"]' ? { href: canonical ?? trailer } : null,
        querySelectorAll: selector => selector === '.web-attributes__badges > *' && badge
            ? [{ innerText: badge, getClientRects: () => hidden ? [] : [{}] }] : []
    };
    const check = vm.runInNewContext(source, {
        document, location: new URL(address ?? trailer), URL,
        getComputedStyle: () => ({ visibility: 'visible' })
    });
    return check('480927');
}

test('recognises a visible unavailable badge on the selected trailer in supported languages', () => {
    for (const badge of [' Content  Unavailable ', 'Contenu indisponible', 'Contenido no disponible']) {
        assert.equal(trailerAvailability({ badge }), true);
    }
});

test('ignores absent and hidden badges and stale pages during trailer navigation', () => {
    const badge = 'Content unavailable';
    assert.equal(trailerAvailability(), false);
    assert.equal(trailerAvailability({ badge, hidden: true }), false);
    assert.equal(trailerAvailability({ badge, address: 'https://tubitv.com/en-gb/movies/310137/feature' }), false);
    assert.equal(trailerAvailability({ badge, canonical: 'https://tubitv.com/en-gb/movies/310137/feature' }), false);
    assert.equal(trailerAvailability({ badge, canonical: 'https://example.org/en-gb/movies/480927/trailer' }), false);
});

test('episode metadata trusts only the matching public record and rejects conflicting parent IDs', () => {
    const files = path.join(__dirname, '../../Shared/TestFixtures/Series');
    for (const name of ['normal-successor', 'season-rollover', 'missing-successor']) {
        const fixture = JSON.parse(fs.readFileSync(path.join(files, name + '.json'), 'utf8'));
        for (const { observation: { anchor } } of fixture.observations) {
            const location = new URL(anchor.canonical_path, 'https://tubitv.com');
            const document = {
                title: 'Fixture episode', querySelector: () => ({ href: location.href }),
                querySelectorAll: selector => selector === '.web-attributes__badges > *' && anchor.content_unavailable
                    ? [{ textContent: 'Content Unavailable' }] : []
            };
            const window = { __data: { video: { byId: { [anchor.id]: anchor } } } };
            const metadata = vm.runInNewContext(load('Metadata'), { window, document, location });
            const read = () => metadata({ id: anchor.id, kind: 'episode' });
            assert.equal(read().catalogue.seriesID, anchor.series_id);
            assert.equal(read().unavailable, anchor.content_unavailable);
            window.__data.video.byId[anchor.id] = { ...anchor, id: '1' };
            assert.equal(read().catalogue.seriesID, null);
            window.__data.video.byId[anchor.id] = anchor;
            window.__REACT_QUERY_STATE__ = {
                queries: [{ state: { data: { pages: [{ ...anchor, series_id: '1' }] } } }]
            };
            assert.equal(read().catalogue.seriesID, null);
        }
    }
});

function fixture(options = {}) {
    const origin = 'https://tubitv.com';
    const address = options.address ?? origin + '/en-gb/movies/42/test';
    const window = {};
    const activities = new WeakMap();
    window.__tubiDeskResumeMedia = { activity: activities, candidate: null };
    let time = 0;
    const film = {
        currentSrc: 'fixture:film', duration: 5400, currentTime: 50, played: { length: 1 },
        readyState: 4, seeking: false, paused: false, ended: false,
        seekable: { length: 1, start: () => 0, end: () => 5399 },
        getBoundingClientRect: () => ({ width: 400, height: 300 }),
        playCalls: 0, play() { this.playCalls++; this.paused = false; return Promise.resolve(); }
    };
    const document = {
        querySelector: () => ({ href: options.canonical ?? address }),
        querySelectorAll: selector => selector === "section video"
            ? options.videos ? options.videos(film) : [film] : options.adIndicators ?? []
    };
    const scope = {
        window, document, location: new URL(options.address ?? address), URL,
        performance: { now: () => time }
    };
    const sample = vm.runInNewContext(load('Playback'), scope);
    const read = (extra = {}) => sample({ id: 'movies/42', duration: 5400, ...extra });
    return { read, film, window, activities, advance: milliseconds => { time += milliseconds; } };
}

test('returns verified progress and applies a seek inside the current film', () => {
    const { read } = fixture();
    assert.equal(read().position, 50);
    assert.equal(read({ target: 911 }).resumed, true);
    assert.equal(read().position, 911);
});

test('ignores another title and an untrusted origin', () => {
    assert.equal(fixture({ canonical: 'https://tubitv.com/movies/43/other' }).read(), null);
    assert.equal(fixture({ address: 'https://example.org/movies/42/test' }).read(), null);
});

test('suppresses ambiguous timelines, advert runtimes and hidden playback', () => {
    assert.equal(fixture({ videos: film => [film, { ...film }] }).read(), null);
    assert.equal(fixture({ videos: film => [{ ...film, duration: 45 }] }).read(), null);
    const { read, window } = fixture();
    window.__tubiDeskSuspended = true;
    assert.equal(read(), null);
});

test('offers one autoplay retry only after a verified timeline remains ready', () => {
    const { read, film, advance } = fixture();
    film.played.length = 0;
    film.paused = true;
    const parameters = { target: 911, retry: 'test-retry' };
    assert.equal(read(parameters), null);
    advance(1999);
    assert.equal(read(parameters), null);
    advance(1);
    assert.equal(read(parameters), 'retry-ready');
    assert.equal(read({ ...parameters, start: true }), null);
    assert.equal(read({ ...parameters, start: true }), null);
    assert.equal(film.playCalls, 1);
});

test('cancels the autoplay retry after trusted playback activity', () => {
    const { read, film, activities } = fixture();
    film.played.length = 0;
    film.paused = true;
    activities.set(film, { source: film.currentSrc, duration: film.duration });
    assert.equal(read({ target: 100, retry: 'test-retry' }), 'retry-cancelled');
    assert.equal(film.playCalls, 0);
});

test('episode seek ignores visible ads even at the episode runtime, and rejects a trailer with the same numeric ID', () => {
    const address = 'https://tubitv.com/en-gb/tv-shows/42/s01-e02-test';
    const markers = [{ getClientRects: () => [{}], matches: () => false, getAttribute: () => 'Ad 1 of 2' }];
    const { read, film } = fixture({ address, adIndicators: markers });
    const episode = { id: 'tv-shows/42', duration: 1200, target: 90 };
    film.duration = 1200;
    assert.equal(read(episode), null);
    assert.equal(film.currentTime, 50);
    markers.length = 0;
    film.duration = 30;
    assert.equal(read(episode), null);
    film.duration = 1200;
    assert.equal(read(episode).position, 90);
    assert.equal(fixture({ address, canonical: 'https://tubitv.com/movies/42/trailer' }).read(episode), null);
});

test('episode autoplay retry waits for a verified programme, and autoplay off waits for Play', () => {
    const { read, film, advance } = fixture({ address: 'https://tubitv.com/en-gb/tv-shows/42/s01-e02-test' });
    const episode = { id: 'tv-shows/42', duration: 1200, target: 90 };
    film.duration = 1200;
    film.played.length = 0;
    film.paused = true;
    assert.equal(read(episode), null);
    assert.equal(film.playCalls, 0);
    const autoplay = { ...episode, retry: 'episode-resume' };
    assert.equal(read(autoplay), null);
    advance(2000);
    assert.equal(read(autoplay), 'retry-ready');
    assert.equal(read({ ...autoplay, start: true }), null);
    film.played.length = 1;
    assert.equal(read(episode).position, 90);
    assert.equal(film.playCalls, 1);
});
