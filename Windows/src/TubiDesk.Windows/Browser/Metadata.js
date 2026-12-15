// The arguments identify a public title. Return only the metadata read by the native toolbar.
((page) => {
    if (location.protocol !== "https:" || location.port ||
        !["tubitv.com", "www.tubitv.com"].includes(location.hostname)) return null;
    function fieldsFromCatalogue(state, reactState, titleID, recordType) {
        const catalogue = state?.video?.byId;
        const records = [catalogue?.[titleID], catalogue?.[titleID.padStart(10, "0")]];
        const queries = reactState?.queries;
        if (Array.isArray(queries)) {
            for (const query of queries.slice(0, 128)) {
                const pages = query?.state?.data?.pages;
                if (Array.isArray(pages)) records.push(...pages.slice(0, 16));
            }
        }
        const matches = records.filter(record => record?.type === recordType && String(record.id) === titleID);
        const imdbIDs = new Set(matches.map(record => record.imdb_id).filter(id => /^tt[0-9]{7,17}$/.test(id)));
        const trailerLists = matches.filter(record => Array.isArray(record.trailers)).map(record =>
            [...new Set(record.trailers.map(trailer => String(trailer?.id))
                .filter(id => /^[1-9][0-9]{0,19}$/.test(id) && id !== titleID))]
        );
        // A populated list can coexist with an earlier empty snapshot of the same title.
        const populated = trailerLists.filter(ids => ids.length);
        const trailerIDs = populated[0]?.filter(id => populated.every(ids => ids.includes(id))) ??
            (trailerLists.length ? [] : null);
        const typed = matches.filter(record => typeof record.detailed_type === "string");
        const isFeatureFilm = typed.length ?
            typed.every(record => record.detailed_type === "movie" && !record.parent_id) : null;
        const episodes = typed.filter(record => record.detailed_type === "episode");
        const seriesNames = new Set(episodes.map(record => record.series_title)
            .filter(name => typeof name === "string" && name.trim()));
        const seriesIDs = new Set(episodes.map(record => String(record.series_id))
            .filter(id => /^[0-9]{1,20}$/.test(id))
            .map(id => id.replace(/^0+/, "")).filter(Boolean));
        return { imdbID: imdbIDs.size === 1 ? [...imdbIDs][0] : null, trailerIDs, isFeatureFilm,
            seriesName: seriesNames.size === 1 ? [...seriesNames][0] : null,
            seriesID: seriesIDs.size === 1 && typed.every(record => record.detailed_type === "episode")
                ? [...seriesIDs][0] : null };
    }
    const canonical = document.querySelector('link[rel="canonical"]')?.href;
    const types = { film: "v", series: "s", episode: "v" };
    return {
        url: location.href, canonical, documentTitle: document.title.slice(0, 512),
        unavailable: Array.from(document.querySelectorAll('.web-attributes__badges > *'))
            .some(badge => /^(content unavailable|contenu indisponible|contenido no disponible)$/i
                .test(badge.textContent.trim().replace(/\s+/g, " "))),
        videoReleaseDate: document.querySelector('meta[property="video:release_date"]')?.content,
        videoDuration: document.querySelector('meta[property="video:duration"]')?.content,
        structuredData: Array.from(document.querySelectorAll('script[type="application/ld+json"]'))
            .slice(0, 32).map(script => script.textContent).filter(value => value.length <= 65536),
        catalogue: fieldsFromCatalogue(window.__data, window.__REACT_QUERY_STATE__, page.id, types[page.kind])
    };
})
