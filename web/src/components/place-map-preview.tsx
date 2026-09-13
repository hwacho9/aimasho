"use client";

import { useId, useState } from "react";
import { googleMapsEmbedUrl, googleMapsPlaceUrl, openStreetMapEmbedUrl } from "@/lib/google-maps-links";
import type { Location } from "@/types/meetup";
import { useLanguage } from "./language-provider";

/** Selected places show only the location essentials: name, address and map. */
export function PlaceMapPreview({ place, collapsible = false }: { place: Location; collapsible?: boolean }) {
  return <PlaceMapPreviewContents key={place.placeId} place={place} collapsible={collapsible} />;
}

function PlaceMapPreviewContents({ place, collapsible }: { place: Location; collapsible: boolean }) {
  const { language } = useLanguage();
  const korean = language === "ko";
  const mapId = useId();
  const [expanded, setExpanded] = useState(true);
  const googleSrc = googleMapsEmbedUrl(place, language);
  const src = googleSrc ?? openStreetMapEmbedUrl(place);

  return <div className="place-map-preview">
    <div className="place-map-heading">
      <div className="place-map-address"><strong>{place.name}</strong>{place.address && <span>{place.address}</span>}</div>
      <a className="place-map-link" href={googleMapsPlaceUrl(place)} target="_blank" rel="noopener noreferrer">
        {korean ? "Google Maps에서 열기 ↗" : "Google Mapsで開く ↗"}
      </a>
    </div>
    {src ? <>
      {collapsible && <button type="button" className="text-button place-map-toggle" aria-expanded={expanded} aria-controls={mapId} onClick={() => setExpanded((value) => !value)}>
        {expanded ? korean ? "지도 접기" : "地図を閉じる" : korean ? "지도 보기" : "地図を見る"}
      </button>}
      <div id={mapId} hidden={!expanded}>
        {expanded && <><iframe className="place-map-frame" title={`${place.name} · ${googleSrc ? "Google Maps" : korean ? "지도" : "地図"}`} src={src} width="600" height="280" loading="lazy" allowFullScreen referrerPolicy="strict-origin-when-cross-origin" />
          {!googleSrc && <p className="place-map-attribution">© <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener noreferrer">OpenStreetMap</a> contributors</p>}</>}
      </div>
    </> : <p className="place-map-note">{korean ? "이 장소에는 지도 좌표가 없어요. 위 Google Maps 링크에서 위치를 확인해 주세요." : "この場所には地図座標がありません。上の Google Maps リンクで場所を確認してください。"}</p>}
  </div>;
}
