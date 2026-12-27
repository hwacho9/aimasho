# DiaryRoll 화면·이벤트 사전

[사용 분석 개요](analytics.md) · [화면 및 행동 목록](../Aimasho/App/DiaryTelemetry.swift) · [전송 조건과 매개변수](../Aimasho/App/DiaryAnalytics.swift)

분석을 허용한 뒤 기록하는 화면 30개, 주요 결과 이벤트 7개, 화면별 행동 이벤트 311개의 기준을 정리했다. 앱이 직접 기록하는 항목만 다룬다. `friend_picker` 화면과 `ui_invite_pick_`으로 시작하는 행동 7개는 빌드 12 이후 추가했다.

- **화면 진입**은 `screen_view`로 확인한다. **버튼을 누른 횟수**와 **작업이 끝난 횟수**는 따로 집계한다. 예를 들어 사진 삭제 버튼을 누르고 확인한 뒤 삭제에 성공하면 세 단계가 각각 기록된다.
- **공유 버튼**은 누른 횟수만 집계한다. 상대방에게 전달됐는지, 상대방이 열었는지는 확인할 수 없다. 초대받은 사람의 참여는 해당 기기에서 기록한 `diary_joined`로 확인한다.
- **저장 성공**은 해당 기능이 저장을 마친 시점이다. 공동 일기에서 기기에 저장한 변경이 다른 참여자의 기기에도 반영됐는지는 이 기록만으로 알 수 없다.
- `app_screen`은 이벤트가 기록될 당시 화면을 알 수 있을 때 붙는다. 비동기 작업 중 화면이 바뀌면 시작한 화면과 결과가 기록된 화면이 다를 수 있다. 검색어, 이름, 일기·사진 내용, 실제 장소, 날짜, 초대 링크, 계정이나 일기 ID는 아래 이벤트의 값으로 보내지 않는다.

## 화면 진입

이벤트 이름은 모두 `screen_view`다. 아래 값이 `screen_name`과 `screen_class`에 들어가며, 직전에 기록한 화면이 있으면 `previous_screen`도 보낸다. 같은 화면을 다시 그릴 때는 중복 기록하지 않는다. 다른 화면을 닫고 돌아오거나 앱이 백그라운드에서 복귀하면 같은 화면도 다시 기록될 수 있다.

### 화면 키 30개

| 화면 키 | 사용자가 보는 화면 |
| --- | --- |
| `welcome` | 로그인 또는 게스트 시작 |
| `profile_setup` | 로그인 후 처음 프로필 설정 |
| `profile_editor` | 기존 프로필 수정 |
| `guest_avatar` | 게스트 아이콘 편집 |
| `archive_error` | 기기에 저장된 일기 목록을 읽지 못한 오류 화면 |
| `activity` | 홈에서 종 아이콘으로 여는 알림함 |
| `home` | 오늘의 사진, 최근 일기, 친구별 사진첩과 달력이 있는 홈 |
| `library` | 사진첩 목록 |
| `calendar` | 사진첩의 달력 보기. 홈에 표시된 달력은 홈 화면에 포함 |
| `new_diary` | 새 일기 작성 |
| `album_settings` | 기존 일기의 앨범 설정 또는 참여자의 읽기 전용 설정 |
| `place_editor` | 장소 이름 입력과 Apple 지도 검색 |
| `diary` | 일기의 시간대별 페이지 |
| `camera` | 앱 내 카메라 |
| `photo_import` | 사진 가져오기와 추가 전 선택 목록 |
| `photo_crop` | 촬영 사진, 가져온 사진 또는 프로필 사진 자르기 |
| `photo_detail` | 개별 사진 상세 보기 |
| `note_editor` | 한마디 작성과 수정 |
| `stationery` | 일기장 디자인 선택 |
| `recap` | 사진을 골라 만드는 돌아보기 ‘오늘의 한 장’ |
| `page_export` | 현재 페이지 이미지 내보내기 |
| `settings` | 앱 설정 |
| `friends` | 설정에서 여는 친구 목록 |
| `friend_picker` | 새 공동 일기나 기존 공동 일기에 초대할 친구를 고르는 화면 |
| `sharing` | 친구를 미리 지정하지 않고 공동 일기 만들기 |
| `sharing_friends` | 선택한 친구와 새 공동 일기 만들기 |
| `sharing_members` | 공동 일기 참여자가 보는 멤버 화면 |
| `invite_friends` | 공동 일기 소유자가 보는 친구 초대 화면 |
| `invite_join` | 초대 링크 입력 또는 확인 중인 참여 화면 |
| `invite_preview` | 참여 전에 초대받은 일기 정보 확인 |

## 주요 결과 이벤트 7개

`diary_type`은 기기에만 저장 중이면 `personal`, 초대를 위해 서버 동기화를 시작한 뒤에는 `shared`다. 같은 일기라도 초대를 시작한 뒤에는 값이 달라질 수 있다. `has_place`는 저장 직후 장소가 있으면 `yes`, 없으면 `no`다. 아래 추가 항목에는 공통 화면 정보인 `app_screen`을 생략했다.

| 이벤트 | 기록 시점 | 추가 항목 |
| --- | --- | --- |
| `diary_created` | 사용자가 새 일기를 만듦. 기존 일기에서 초대를 시작한 경우에는 다시 기록하지 않음. 오늘 사진을 넣으면서 자동으로 생긴 일기는 제외 | `diary_type`, `has_place` |
| `diary_invite_created` | 새 링크를 발급하거나 새 일기 또는 기존 일기에 친구를 직접 초대함. 링크 재사용은 제외하며 여러 명을 한 번에 초대해도 1회 | 없음 |
| `diary_joined` | 초대 링크 또는 홈에서 받은 초대를 수락하고 공동 일기를 기기에 새로 추가함. 이미 참여한 일기를 여는 경우는 제외 | 없음 |
| `diary_photo_added` | 촬영하거나 가져온 사진을 일기에 저장함. 한 번에 여러 장을 넣어도 1회 | `diary_type` |
| `diary_note_added` | 새 한마디를 저장함. 기존 한마디 수정과 이동은 제외 | `diary_type` |
| `diary_sticker_added` | 새 스티커를 붙여 저장함. 이동은 제외 | `diary_type` |
| `diary_place_changed` | 기존 앨범의 장소 추가, 변경 또는 삭제를 저장함. 처음 만들 때 지정한 장소는 `diary_created`에서 확인 | `diary_type`, `has_place` |

예시 일기에서 사진, 한마디, 스티커를 추가한 경우 위 세 가지 추가 이벤트에서는 제외한다. 버튼과 화면 이용 기록은 남을 수 있다.

## 행동 이벤트 311개

각 행의 영문 이름이 실제 이벤트 이름이다. ‘요청’은 처리를 시작한 시점, ‘확인’은 확인창에서 사용자가 선택한 시점이다. 취소 버튼이 있는 화면을 아래로 쓸어 닫으면 버튼 취소 횟수에 포함되지 않을 수 있다.

`_input`으로 끝나는 이벤트는 해당 양식에서 사용자가 그 항목을 처음 직접 변경할 때 한 번 기록한다. 입력한 값이나 글자 수는 보내지 않는다. 입력 후 저장하지 않고 닫아도 입력을 시작한 기록은 남는다.

### 시작과 계정

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_welcome_guest` | 시작 화면에서 게스트로 계속하기를 누름 |
| `ui_account_retry` | Apple 계정 상태 준비를 다시 시도함 |
| `ui_account_link_mode` | 계정 연결 방식을 ‘처음 연결’로 변경함 |
| `ui_account_recover_mode` | ‘이미 연결했어요’로 변경함 |
| `ui_account_link_toggle` | 기기의 공동 일기를 Apple 계정에 연결하는 동의 선택을 바꿈 |
| `ui_account_login_start` | Apple 로그인 절차를 시작함 |
| `ui_account_login_cancel` | Apple 로그인 절차를 취소함 |
| `ui_account_login_failed` | Apple 인증 또는 계정 연결에 실패함 |
| `ui_account_login_success` | Apple 계정 연결 또는 로그인을 마침 |
| `ui_account_restore` | 사용자가 공동 일기 불러오기를 요청함 |
| `ui_account_restore_success` | 수동으로 요청한 공동 일기 복구가 재시도 필요 없이 끝남 |
| `ui_account_restore_failed` | 수동 복구에 실패하거나 일부 항목에 재시도가 필요함 |
| `ui_account_logout_prompt` | 로그아웃 확인창을 요청함 |
| `ui_account_logout_cancel` | 확인창에서 로그아웃을 취소함 |
| `ui_account_logout_confirm` | 확인창에서 로그아웃을 진행하기로 함 |
| `ui_account_logout_success` | 로그아웃 처리가 끝남 |
| `ui_account_logout_failed` | 로그아웃 처리에 실패함 |
| `ui_archive_retry` | 기존 일기를 읽지 못한 화면에서 다시 불러오기를 누름 |
| `ui_save_error_close` | 저장 오류 안내에서 닫기 버튼을 누름 |

### 설정, 프로필, 친구

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_settings_done` | 설정에서 완료를 누름 |
| `ui_language_change` | 앱 언어 설정값이 바뀜 |
| `ui_settings_privacy` | 설정의 개인정보 버튼을 누름. 분석 허용 상태에서만 기록 |
| `ui_settings_edit_profile` | 로그인한 계정의 프로필 편집을 선택함 |
| `ui_settings_edit_avatar` | 게스트 아이콘 편집을 선택함 |
| `ui_settings_edit_guest_name` | 게스트가 설정을 연 후 처음으로 이름을 수정함. 방문당 최대 1회 |
| `ui_settings_friends_tap` | 친구 목록으로 가는 항목을 누름 |
| `ui_settings_invite` | 설정에서 친구 초대를 누름 |
| `ui_friends_invite` | 친구 목록에서 친구 초대를 누름 |
| `ui_friends_open_album` | 친구 목록에서 해당 친구와 함께한 사진첩을 선택함 |
| `ui_profile_cancel` | 프로필 편집을 취소함 |
| `ui_profile_retry` | 프로필 불러오기를 재시도함 |
| `ui_profile_skip` | 초기 프로필 조회 또는 저장 실패 후 나중에 설정하기를 선택함 |
| `ui_profile_name_input` | 프로필 설정 또는 수정에서 이름을 처음 직접 바꿈 |
| `ui_profile_save` | 프로필 저장을 요청함 |
| `ui_profile_avatar_save` | 프로필 저장 중 바뀐 아이콘을 적용하도록 요청함 |
| `ui_profile_save_success` | 프로필 저장 처리를 마침. 아이콘 업로드 완료 여부는 별도 |
| `ui_profile_save_failed` | 프로필 저장에 실패함 |
| `ui_avatar_picker_open` | 아이콘에 사용할 사진 선택 버튼을 누름 |
| `ui_avatar_photo_selected` | 아이콘으로 사용할 사진을 선택함 |
| `ui_avatar_photo_load_failed` | 선택한 아이콘 사진을 불러오지 못함 |
| `ui_avatar_preset` | 다른 기본 제공 아이콘을 선택함 |
| `ui_avatar_reset` | 아이콘 초기화를 누름 |
| `ui_guest_avatar_cancel` | 게스트 아이콘 편집을 취소함 |
| `ui_guest_avatar_save` | 게스트 아이콘 저장을 누름. 변경이 없어도 기록 |

### 알림

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_push_enable` | 앱 설정에서 공동 일기 알림 켜기를 요청함 |
| `ui_push_disable` | 앱 설정에서 공동 일기 알림 끄기를 요청함 |
| `ui_push_permission_allow` | iOS 알림 권한 요청에 허용 응답을 받음 |
| `ui_push_permission_decline` | iOS 알림 권한 요청에 거절 응답을 받음 |
| `ui_push_open_settings` | 알림 권한을 바꾸기 위해 기기 설정 열기를 누름 |
| `ui_push_retry` | 알림 설정 재시도를 누름 |
| `ui_push_open` | 사용자가 유효한 공동 일기 알림을 눌러 앱이 열기 요청을 받음 |

### 홈

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_home_activity` | 홈에서 종 아이콘을 누름 |
| `ui_home_sharing` | 홈에서 친구 초대 또는 링크 참여 버튼을 누름 |
| `ui_home_settings` | 설정을 누름 |
| `ui_home_new_diary` | 상단 새 일기 버튼을 누름 |
| `ui_home_first_diary` | 일기가 없는 홈에서 첫 번째 일기 만들기를 누름 |
| `ui_home_capture` | 오늘의 사진 영역에서 촬영 버튼을 누름 |
| `ui_home_first_photo` | 오늘 일기가 없을 때 빈 사진 영역을 눌러 촬영을 요청함 |
| `ui_home_import` | 오늘 일기에 사진 가져오기를 누름 |
| `ui_home_today_open` | 오늘 일기의 사진 영역을 눌러 열기를 요청함 |
| `ui_home_group_open` | 친구별 사진첩에서 친구 또는 모임을 선택함 |
| `ui_home_group_pin` | 친구별 사진첩의 메뉴에서 홈 고정을 선택함 |
| `ui_home_group_unpin` | 친구별 사진첩의 메뉴에서 고정 해제를 선택함 |
| `ui_home_library` | 사진첩 전체 보기를 누름 |
| `ui_home_sample_open` | 예시 일기를 선택함 |
| `ui_home_recent_open` | 최근 일기를 선택함 |
| `ui_home_album_settings` | 최근 일기 오른쪽 위 ‘다이어리 설정’을 누름 |
| `ui_home_album_delete` | 최근 일기의 메뉴에서 전체 삭제를 선택함 |
| `ui_home_calendar_new` | 홈 달력에서 해당 날짜의 새 일기 작성을 선택함 |
| `ui_home_calendar_choose` | 여러 일기가 있는 날을 눌러 선택창을 띄움 |
| `ui_home_calendar_cancel` | 일기 선택창에서 취소를 누름 |
| `ui_home_calendar_open` | 달력에서 일기 한 권을 바로 열거나 선택창에서 한 권을 고름 |
| `ui_home_memory_open` | 지난 추억의 일기를 선택함 |

### 알림함

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_activity_all` | 전체를 선택함 |
| `ui_activity_invites` | 초대를 선택함 |
| `ui_activity_photos` | 친구가 올린 사진을 보려고 사진을 선택함 |
| `ui_activity_reactions` | 반응을 선택함 |
| `ui_activity_mark_all_read` | 모든 탭의 알림을 읽음으로 표시함 |
| `ui_activity_open` | 알림에서 관련 일기나 페이지를 열려고 누름 |
| `ui_activity_open_failed` | 관련 일기를 서버에서 불러오지 못함 |
| `ui_activity_refresh` | 직접 새로고침하거나 다시 시도함 |
| `ui_activity_close` | 알림함의 닫기 버튼을 누름 |

초대에 응답할 때는 홈과 같은 `ui_inbox_` 이벤트를 기록한다. 알림함의 내용과 읽음 목록은 분석에 보내지 않는다.

### 사진첩과 달력

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_library_close` | 사진첩 닫기를 누름 |
| `ui_library_show_calendar` | 사진첩을 달력 보기로 전환함 |
| `ui_library_show_grid` | 달력에서 전체 일기 보기로 전환함 |
| `ui_calendar_previous_month` | 홈 또는 사진첩 달력에서 이전 달로 이동함 |
| `ui_calendar_next_month` | 홈 또는 사진첩 달력에서 다음 달로 이동함 |
| `ui_calendar_today` | 홈 또는 사진첩 달력에서 오늘을 누름 |
| `ui_calendar_select_day` | 사진첩 달력에서 하루를 선택함 |
| `ui_calendar_clear_day` | 사진첩 달력에서 선택한 날짜를 다시 눌러 선택을 해제함 |
| `ui_library_full_month` | 날짜별 목록에서 한 달 전체 보기를 누름 |
| `ui_library_filter_all` | 함께한 사람 필터에서 전체를 선택함 |
| `ui_library_filter_friend` | 한 친구와 함께한 일기로 필터링함 |
| `ui_library_filter_group` | 여러 친구의 모임으로 필터링함 |
| `ui_library_pin` | 선택한 친구 또는 모임의 사진첩을 홈에 고정함 |
| `ui_library_unpin` | 선택한 사진첩의 홈 고정을 해제함 |
| `ui_library_search` | 검색창에 공백 외의 문자가 들어와 검색이 시작됨. 이어지는 글자 입력은 제외 |
| `ui_library_clear_search` | 검색어 지우기 버튼을 누름 |
| `ui_library_open_diary` | 사진첩에서 일기를 선택함 |
| `ui_library_album_settings` | 사진첩에서 앨범 설정을 선택함 |
| `ui_library_album_delete` | 사진첩의 일기 메뉴에서 전체 삭제를 선택함 |
| `ui_library_new_diary` | 사진첩에서 새 일기 작성을 선택함 |
| `ui_library_capture` | 사진첩에서 오늘 찍기를 누름 |
| `ui_library_invite_group` | 선택한 친구들과 공동 일기를 만들고 초대하는 버튼을 누름 |
| `ui_library_invite_needs_name` | 초대에 필요한 본인 이름이 없어 입력 화면으로 이동함 |
| `ui_library_invite_failed` | 사진첩에서 바로 시도한 공동 일기 생성과 초대에 실패함 |

### 새 일기와 앨범 설정

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_new_diary_create` | 새 일기 만들기를 요청함 |
| `ui_new_diary_cancel` | 새 일기 화면에서 취소를 누름 |
| `ui_new_diary_failed` | 새 일기를 저장하지 못함 |
| `ui_album_cancel` | 앨범 설정에서 취소 또는 닫기를 누름 |
| `ui_album_invite_link` | 친구 목록이 비어 있을 때 초대 화면을 엶 |
| `ui_album_invite_friends` | 친구 목록을 사용할 수 있는 일기에서 초대 화면을 엶 |
| `ui_album_tag_friend` | 사진첩 분류용 친구 태그를 선택함 |
| `ui_album_untag_friend` | 사진첩 분류용 친구 태그를 해제함 |
| `ui_album_title_input` | 새 일기 작성 또는 앨범 설정에서 제목을 처음 직접 바꿈 |
| `ui_album_date_input` | 새 일기 작성 또는 앨범 설정에서 날짜를 처음 직접 바꿈 |
| `ui_album_save` | 기존 앨범의 설정 저장을 요청함 |
| `ui_album_save_success` | 앨범 설정 저장이 정상 종료됨. 변경 없이 저장한 경우도 포함 |
| `ui_album_save_failed` | 앨범 설정 저장에 실패함. 공동 일기 변경 충돌도 포함 |
| `ui_album_title_edited` | 설정 저장에 성공했고 원래 제목과 달라짐 |
| `ui_album_date_edited` | 설정 저장에 성공했고 원래 날짜와 달라짐 |
| `ui_album_delete_request` | 앨범 설정 또는 일기 화면에서 앨범 전체 삭제를 요청함 |
| `ui_album_delete_cancel` | 앨범 삭제 확인창에서 취소를 누름 |
| `ui_album_delete_confirm` | 앨범 삭제 확인창에서 삭제를 선택함 |
| `ui_album_delete_success` | 앨범 전체 삭제에 성공함 |
| `ui_album_delete_failed` | 앨범 전체 삭제 처리에 실패함 |

### 장소

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_place_open` | 장소 추가 또는 편집을 누름 |
| `ui_photo_place_lookup` | 선택한 사진의 대략적인 촬영 위치로 장소 이름 찾기를 요청함 |
| `ui_photo_place_stop` | 촬영 장소 조회 중단을 누름 |
| `ui_place_use_photo` | 페이지 장소 편집에서 사진의 장소 이름을 선택함 |
| `ui_page_place_changed` | 페이지 장소 이름을 저장·변경하거나 삭제함 |
| `ui_photo_place_changed` | 사진 상세에서 장소 이름을 저장·변경하거나 삭제함 |
| `ui_place_input` | 장소 입력란을 처음 직접 수정함 |
| `ui_place_clear` | 입력란의 지우기 버튼을 누름 |
| `ui_place_search` | Apple 지도에서 검색 버튼을 누름 |
| `ui_place_search_results` | 선택 가능한 장소 검색 결과가 있음 |
| `ui_place_search_empty` | 장소 검색이 끝났지만 선택할 결과가 없음 |
| `ui_place_search_failed` | 지도 검색 처리에 실패함 |
| `ui_place_select_result` | 검색 결과 중 한 장소를 선택함 |
| `ui_place_remove` | 장소 삭제를 눌러 작성 중인 양식에서 장소를 비움 |
| `ui_place_cancel` | 장소 편집에서 취소를 누름 |
| `ui_place_apply` | 완료를 눌러 장소를 작성 중인 양식에 반영함. 일기 저장은 별도 |

### 공동 일기 만들기와 참여

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_sharing_create_tab` | 참여에서 만들기 탭으로 이동함 |
| `ui_sharing_join_tab` | 만들기에서 참여 탭으로 이동함 |
| `ui_sharing_title_input` | 공동 일기 만들기 양식에서 제목을 처음 직접 바꿈 |
| `ui_sharing_name_input` | 공동 일기 만들기 또는 참여 양식에서 본인 이름을 처음 직접 바꿈 |
| `ui_sharing_date_change` | 새 공동 일기 양식에서 날짜가 바뀜 |
| `ui_sharing_create` | 공동 일기와 초대 링크 만들기를 요청함 |
| `ui_sharing_create_with_friends` | 선택한 친구들과 공동 일기 만들기 및 초대를 요청함 |
| `ui_sharing_create_failed` | 공동 일기 만들기 양식에서 생성 처리에 실패함 |
| `ui_sharing_join` | 초대 미리보기에서 공동 일기 참여를 요청함 |
| `ui_sharing_join_failed` | 링크를 통한 공동 일기 참여에 실패함 |
| `ui_sharing_open_diary` | 공동 일기 화면 하단의 일기 열기를 누름 |
| `ui_sharing_close` | 공동 일기 화면의 닫기를 누름 |
| `ui_link_invalid` | 앱이 받은 URL에서 초대 토큰을 읽지 못함 |
| `ui_invite_link_input` | 공동 일기 참여 양식에서 초대 링크 또는 코드 입력란을 처음 직접 수정함 |
| `ui_invite_link_open` | 앱이 받은 URL에서 초대 토큰을 읽음. 유효기간이나 참여 여부 확인 전 |
| `ui_invite_open_existing` | 초대 링크로 이미 참여 중인 일기를 불러와 열기를 요청함 |
| `ui_invite_preview_failed` | 초대 정보 확인에 실패함. 만료, 정원 초과, 기존 일기 조회 실패 등 포함 |
| `ui_invite_preview_retry` | 초대 정보 확인을 다시 시도함 |
| `ui_invite_replace_link` | 다른 초대 링크를 입력하기로 함 |
| `ui_invite_retry` | 초대 링크 발급을 재시도함 |
| `ui_invite_share_tap` | 초대 링크 공유 버튼을 누름 |
| `ui_invite_copy` | 초대 링크 복사를 누름 |
| `ui_invite_pick_open` | 친구 목록에서 추가 또는 초대할 친구 변경을 누름 |
| `ui_invite_pick_add` | 초대할 친구 한 명을 선택함. 선택한 친구의 이름과 계정은 기록하지 않음 |
| `ui_invite_pick_remove` | 초대 전에 친구 한 명의 선택을 해제함 |
| `ui_invite_pick_cancel` | 친구 선택 화면에서 취소 버튼을 누름 |
| `ui_invite_pick_apply` | 새 공동 일기에 초대할 친구의 선택을 확정함. 실제 발송은 일기 생성 시점 |
| `ui_invite_pick_send` | 기존 일기에 선택한 친구를 초대하려고 초대 보내기를 누름 |
| `ui_invite_pick_failed` | 친구 선택 화면에서 초대 처리가 실패함 |
| `ui_inbox_name_input` | 홈에서 받은 초대에 응답할 때 본인 이름을 처음 직접 바꿈 |
| `ui_inbox_accept` | 홈에 도착한 초대를 수락하기로 함 |
| `ui_inbox_decline` | 홈에 도착한 초대를 거절하기로 함 |
| `ui_inbox_decline_success` | 초대 거절 처리가 끝남 |
| `ui_inbox_respond_failed` | 초대 수락 또는 거절 처리에 실패함 |
| `ui_inbox_dismiss_error` | 초대 응답 오류 안내를 닫음 |

### 일기 열기와 설정

빌드 13에서 기록하던 `ui_diary_menu_tap`과 `ui_diary_settings`는 상단 메뉴를 없애면서 제외하고 기존 일기의 초대 전환 관련 이벤트 3개를 추가했다. 앱 설정은 홈에서 연다.

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_diary_opened` | 기존 일기를 활성화하고 일기 화면으로 이동을 시작함 |
| `ui_diary_open_failed` | 열려는 일기를 현재 일기로 지정해 저장하는 데 실패함 |
| `ui_diary_home` | 일기에서 홈으로 돌아감 |
| `ui_diary_library` | 일기에서 사진첩 열기를 요청함 |
| `ui_diary_companions` | 일기에서 초대·참여자 안내줄을 누름 |
| `ui_diary_album_settings` | 일기 오른쪽 위 ‘다이어리 설정’을 누름 |
| `ui_diary_invite_existing` | 기존 일기에서 처음으로 링크 발급 또는 초대 전송을 요청함 |
| `ui_diary_sharing_enabled` | 기존 일기와 서버 연결을 저장함. 사진과 한마디는 이어서 동기화하며 초대 발송 여부는 별도로 기록함 |
| `ui_diary_sharing_failed` | 기존 일기를 서버와 연결하지 못함 |
| `ui_diary_capture` | 일기에서 사진 촬영을 요청함 |
| `ui_diary_photo_limit` | 공동 일기에 사진이 이미 200장 있어 촬영이 제한됨 |
| `ui_diary_import` | 일기에서 사진 가져오기를 선택함 |
| `ui_diary_photo_open` | 일기에서 개별 사진의 상세 보기를 선택함 |
| `ui_diary_note` | 한마디 작성 화면 열기를 요청함 |
| `ui_diary_edit_note` | 기존 한마디를 지정해 편집 화면 열기를 요청함 |
| `ui_diary_stationery` | 일기장 디자인 선택 화면 열기를 요청함 |
| `ui_diary_recap` | 돌아보기 열기를 요청함 |
| `ui_diary_export` | 현재 페이지 내보내기를 선택함 |

### 시간대와 페이지

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_hour_select` | 시간 표시를 눌러 해당 시간대의 첫 페이지를 선택함 |
| `ui_hour_previous` | 이전 시간대 버튼을 누름 |
| `ui_hour_next` | 다음 시간대 버튼을 누름 |
| `ui_page_previous` | 같은 시간대의 이전 페이지 버튼을 누름 |
| `ui_page_next` | 같은 시간대의 다음 페이지 버튼을 누름 |
| `ui_page_swipe_previous` | 쓸어 넘기기로 이전 페이지 이동이 확정됨 |
| `ui_page_swipe_next` | 쓸어 넘기기로 다음 페이지 이동이 확정됨 |
| `ui_page_delete_request` | 현재 페이지 삭제를 요청함 |
| `ui_page_delete_blocked` | 삭제할 수 없는 페이지라 보호 안내가 표시됨 |
| `ui_page_delete_cancel` | 페이지 삭제 확인창에서 취소를 누름 |
| `ui_page_delete_confirm` | 확인창에서 현재 페이지 삭제를 선택함 |
| `ui_page_delete_stale` | 확인한 페이지가 현재 위치나 최신 일기 상태와 맞지 않아 삭제를 멈춤 |
| `ui_page_delete_failed` | 페이지 삭제 결과를 저장하지 못함 |
| `ui_page_deleted` | 페이지 삭제 결과를 저장함 |
| `ui_scene_title_open` | 현재 시간대의 장면 제목 편집창을 엶 |
| `ui_scene_title_cancel` | 장면 제목 편집을 취소함 |
| `ui_scene_title_saved` | 장면 제목을 저장함 |
| `ui_scene_title_save_failed` | 장면 제목 저장에 실패함 |

### 한마디와 스티커

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_notes_hide` | 페이지의 한마디를 숨김 |
| `ui_notes_show` | 숨긴 한마디를 다시 표시함 |
| `ui_note_sample_author` | 예시 일기에서 한마디 작성자를 변경함 |
| `ui_note_select_edit` | 한마디 편집 화면의 목록에서 수정할 항목을 선택함 |
| `ui_note_input` | 한마디 작성 또는 수정에서 내용을 처음 직접 바꿈 |
| `ui_note_submit` | 새 한마디 저장을 요청함 |
| `ui_note_update_submit` | 기존 한마디 수정 저장을 요청함 |
| `ui_note_edited` | 기존 한마디 내용이나 작성자 변경이 저장됨 |
| `ui_note_save_failed` | 한마디 추가 또는 수정 저장에 실패함 |
| `ui_note_moved` | 한마디 위치 변경을 저장함 |
| `ui_note_move_failed` | 한마디 위치 변경을 저장하지 못함 |
| `ui_note_delete_tap` | 한마디 삭제 버튼을 누름 |
| `ui_note_deleted` | 한마디를 삭제하고 저장함 |
| `ui_note_delete_failed` | 한마디를 삭제하지 못했거나 삭제 결과를 저장하지 못함 |
| `ui_note_close` | 한마디 편집 화면에서 닫기를 누름 |
| `ui_stickers_open` | 스티커 편집을 켬 |
| `ui_stickers_close` | 스티커 편집 버튼을 다시 눌러 끔 |
| `ui_sticker_select` | 추가할 스티커를 선택함 |
| `ui_sticker_limit` | 공동 일기의 해당 시간대에 스티커가 이미 32개 있어 추가가 제한됨 |
| `ui_sticker_save_failed` | 새 스티커 저장에 실패함 |
| `ui_sticker_moved` | 스티커 위치 변경을 저장함 |
| `ui_sticker_move_failed` | 스티커 위치 변경을 저장하지 못함 |
| `ui_sticker_removed` | 스티커를 삭제하고 저장함 |
| `ui_sticker_remove_failed` | 스티커를 삭제하지 못했거나 삭제 결과를 저장하지 못함 |

### 카메라

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_camera_access_denied` | 카메라 접근이 거부되거나 제한됨 |
| `ui_camera_unavailable` | 사용할 수 있는 카메라가 없음 |
| `ui_camera_start_failed` | 카메라를 시작하지 못함 |
| `ui_camera_interrupted` | 카메라 세션이 중단됨 |
| `ui_camera_open_settings` | 카메라 권한을 바꾸기 위해 기기 설정 열기를 누름 |
| `ui_camera_retry` | 카메라 실행 재시도를 누름 |
| `ui_camera_fallback_library` | 카메라를 쓸 수 없는 화면에서 사진 가져오기를 선택함 |
| `ui_camera_library` | 촬영 화면에서 사진 가져오기를 선택함 |
| `ui_camera_flash_toggle` | 플래시 설정을 바꿈 |
| `ui_camera_flip` | 전면과 후면 카메라 전환을 요청함 |
| `ui_camera_focus` | 촬영 화면을 눌러 초점 맞추기를 요청함 |
| `ui_camera_shutter` | 셔터 버튼을 누름 |
| `ui_camera_captured` | 촬영한 사진을 받아 확인 단계로 넘어감. 일기 저장 전 |
| `ui_camera_capture_failed` | 촬영에 실패함 |
| `ui_camera_retake` | 촬영한 사진을 확인하다 다시 찍기를 누름 |
| `ui_camera_save_failed` | 촬영한 사진을 일기에 저장하지 못함 |
| `ui_camera_save_retry` | 저장 실패 후 촬영한 사진 저장을 다시 시도함 |
| `ui_camera_discard` | 저장 실패 후 보류 중인 촬영 사진을 버리기로 함 |
| `ui_camera_close` | 카메라의 닫기 버튼을 누름 |

### 사진 가져오기와 자르기

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_photo_picker_open` | 가져올 사진을 고르는 버튼을 누름 |
| `ui_photo_picker_selected` | 사진 선택기에서 한 장 이상 선택해 돌아옴. 선택 묶음당 1회 |
| `ui_photo_import_read_failed` | 선택한 사진을 읽는 중 오류가 발생함. 한 묶음에서 첫 오류만 기록 |
| `ui_photo_import_author_changed` | 가져올 사진의 작성자를 변경함 |
| `ui_photo_import_time_changed` | 가져올 사진에서 촬영 시각을 바꿈 |
| `ui_photo_import_deselect` | 추가 전 선택 목록에서 사진을 뺌 |
| `ui_photo_import_submit` | 선택한 사진 추가 버튼을 누름 |
| `ui_photo_import_save_failed` | 가져온 사진 파일 준비 또는 일기 저장에 실패함 |
| `ui_photo_import_cancel` | 사진 가져오기를 취소함 |
| `ui_photo_crop_load_failed` | 자를 사진의 원본을 불러오지 못함 |
| `ui_photo_crop_aspect_changed` | 다른 자르기 비율을 선택함 |
| `ui_photo_crop_pan` | 자르기 화면에서 배율 변경 없이 사진을 이동해 자를 영역이 바뀜 |
| `ui_photo_crop_zoom` | 손가락 동작이나 슬라이더 조작을 마친 뒤 배율이 바뀜 |
| `ui_photo_crop_reset` | 자르기 초기화를 누름 |
| `ui_photo_crop_apply` | 자르기 화면에서 추가 또는 완료를 누름 |
| `ui_photo_crop_applied` | 자르기 적용 처리가 끝남. 프로필이나 일기 저장 완료는 별도 |
| `ui_photo_crop_apply_failed` | 자르기 적용에 실패함 |
| `ui_photo_crop_cancel` | 가져온 사진 또는 프로필 사진 자르기를 취소함 |

### 사진 상세, 배치, 삭제

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_photo_detail_close` | 사진 상세 보기에서 닫기를 누름 |
| `ui_photo_share_tap` | 사진 한 장의 공유 버튼을 누름 |
| `ui_photo_time_edit` | 사진 상세 보기에서 촬영 시각을 처음 변경함 |
| `ui_photo_retime_submit` | 변경한 촬영 시각 저장을 요청함 |
| `ui_photo_retimed` | 사진에 새 촬영 시각이 저장됨 |
| `ui_photo_retime_failed` | 촬영 시각 저장 또는 변경 후 페이지 찾기에 실패함 |
| `ui_photo_star_tap` | 사진 상세 보기에서 별표 버튼을 누름 |
| `ui_photo_starred` | 사진 별표 추가를 저장함 |
| `ui_photo_unstarred` | 사진 별표 해제를 저장함 |
| `ui_photo_star_failed` | 사진 별표 변경을 저장하지 못함 |
| `ui_photo_lift` | 사진을 길게 눌러 옮길 수 있는 상태가 됨 |
| `ui_photo_actions_open` | 사진을 길게 누른 뒤 거의 이동하지 않고 놓아 사진 메뉴를 엶 |
| `ui_photo_actions_cancel` | 사진 메뉴에서 취소를 누름 |
| `ui_photo_drag_miss` | 사진을 끌어 놓았지만 자리를 바꿀 다른 사진이 없음 |
| `ui_photo_swapped` | 끌기 또는 메뉴로 두 사진의 자리를 바꾸고 저장함 |
| `ui_photo_swap_failed` | 두 사진의 자리 교환 또는 저장에 실패함 |
| `ui_photo_delete_request` | 일기 페이지의 사진 메뉴에서 삭제를 선택함 |
| `ui_photo_detail_delete_tap` | 사진 상세 보기에서 삭제를 누름 |
| `ui_photo_delete_cancel` | 사진 삭제 확인창에서 취소를 누름 |
| `ui_photo_delete_confirm` | 확인창에서 사진 삭제를 선택함 |
| `ui_photo_deleted` | 일기에서 사진을 삭제하고 저장함. 기기 사진 보관함의 원본은 유지 |
| `ui_photo_delete_failed` | 일기에서 사진을 삭제하지 못했거나 삭제 결과를 저장하지 못함 |

### 일기장 꾸미기와 돌아보기

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_stationery_select` | 다른 종이 디자인을 선택함 |
| `ui_stationery_apply` | 이 일기의 모든 페이지에 선택한 종이를 적용하도록 요청함 |
| `ui_stationery_saved` | 종이 디자인을 저장함 |
| `ui_stationery_save_failed` | 종이 디자인 저장에 실패함 |
| `ui_stationery_cancel` | 일기장 꾸미기를 취소함 |
| `ui_recap_frame_changed` | 돌아보기의 이미지 프레임을 변경함 |
| `ui_recap_pick_three` | ‘외출 세 컷’을 눌러 사진 세 장 자동 선택을 요청함 |
| `ui_recap_select_photo` | 돌아보기에 넣을 사진을 선택함 |
| `ui_recap_deselect_photo` | 돌아보기의 사진 선택을 해제함 |
| `ui_recap_favorite_toggle` | 돌아보기에서 사진 별표 버튼을 누름 |
| `ui_recap_close` | 돌아보기에서 닫기를 누름 |

### 이미지 내보내기

| 이벤트 | 기록 시점 |
| --- | --- |
| `ui_page_export_close` | 현재 페이지 내보내기 화면에서 닫기를 누름 |
| `ui_export_title_toggle` | 내보낼 이미지에 제목을 포함할지 바꿈 |
| `ui_export_note_toggle` | 내보낼 이미지에 한마디를 포함할지 바꿈 |
| `ui_export_render_failed` | 내보낼 내용이 있지만 이미지 생성에 실패함 |
| `ui_export_save` | 완성된 이미지 저장 버튼을 누름 |
| `ui_export_access_denied` | iOS 사진 보관함에 이미지를 추가할 권한이 없음 |
| `ui_export_saved` | 이미지 저장에 성공함 |
| `ui_export_save_failed` | 이미지 저장에 실패함 |
| `ui_export_share_tap` | 돌아보기 또는 페이지 이미지의 공유 버튼을 누름 |
