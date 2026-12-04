# Change Log

All notable changes to this project will be documented in this file. The format is based on [Keep a Changelog](https://keepachangelog.com), and this project adheres to [Semantic Versioning](https://semver.org).

## [4.0.0] - 26-11-2026

> [!IMPORTANT]
> Import the new GetConnector(s) in AFAS Profit and give the App Connector access before updating the task script. See the README for the required GetConnector(s).

### Added
- Added validation of the employee number: a value with a comma or semicolon is rejected, because AFAS uses these characters to separate filter values.
- Added a check on an empty `access_token` in the OAuth token response.

### Changed
- Changed the AFAS GetConnector to `T4E_HelloID_Target_Employees` of [HelloID-Conn-Prov-Target-AFAS-Profit-Employees](https://github.com/Tools4everBV/HelloID-Conn-Prov-Target-AFAS-Profit-Employees) (breaking: replaces `T4E_HelloID_Users_v2`). The employee is queried on `EmId` and the field ids are equal to the AFAS field codes.
- Changed the AFAS update to only send changed fields and to clear a field with an empty string when the new value is empty.
- Changed AFAS error handling: the task fails with a clear message when no employee or multiple employees are found, or when the person number (`BcCo`) or a mapped field is missing in the GetConnector.
- Replaced the separate AFAS error functions with `Resolve-AFASProfitError`.
- Changed the task script to the structure of HelloID-Conn-SA-Full-EntraID-AFAS-Update-UPN-Mail: a header, an init region with all global and form variables, a functions region and one region per system, with the same AFAS region in all AFAS tasks.
- Replaced `Get-ErrorMessage` with `Resolve-MicrosoftGraphAPIError`.
- Changed the datasource script to the same structure and Entra ID functions as the task script.
- Changed the comparison with the current AFAS values to be case-sensitive, so a change of only the casing is sent to AFAS.
- Changed the phone number validation of the form to the same patterns in the AD and Entra ID forms: mobile `+31612345678`, fixed `088-1234567` or `0161-123456`.
- Changed the search field of the form to required, like the other forms.
- Changed the AFAS mapping to also update the fixed phone number [TeNr], like the AD version. The info banner about the mobile number only was removed from the form.

### Fixed
- The Entra ID audit log message on an error did not contain the Microsoft Graph error, for example when the user is synced from on-premises Active Directory.

## [3.0.0] - 29-09-2026

### Changed
- Changed authentication to OAuth client credentials (breaking: `AFASToken` global variable replaced by `AFASClientId` and `AFASClientSecret`)

## [2.0.1] - 27-05-2026

### Fixed

- Updated `README.md` to the right permissions.

## [2.0.0] - 20-05-2026

### Changed

- Standardized datasource and task resource naming to the current convention for Entra ID/AFAS update-phone assets.
- Refactored lookup datasource and update task scripts for the revised convention and setup flow.
- Refreshed `README.md` to match the revised configuration and behavior.


## [1.0.0] - 12-09-2024

Initial release
