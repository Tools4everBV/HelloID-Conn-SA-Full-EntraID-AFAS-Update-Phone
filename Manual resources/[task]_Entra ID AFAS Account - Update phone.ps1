#region init

# Enable TLS1.2
[System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12

$VerbosePreference = "SilentlyContinue"
$InformationPreference = "Continue"
$WarningPreference = "Continue"

# variables configured in form:
$userPrincipalName = $form.gridUsers.userPrincipalName
$entraidGUID = $form.gridUsers.id
$displayname = $form.gridUsers.displayName
$phoneMobile = $form.mobilePhone
$phoneMobileOld = $form.gridUsers.mobilePhone
$phoneFixed = $form.businessPhones
$phoneFixedOld = $form.gridUsers.businessPhones
$employeeID = $form.gridUsers.employeeId
#endregion init

#region Entra ID functions
function Get-ErrorMessage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]
        $ErrorObject
    )
    process {
        $httpErrorObj = [PSCustomObject]@{
            ScriptLineNumber    = $ErrorObject.InvocationInfo.ScriptLineNumber
            Line                = $ErrorObject.InvocationInfo.Line
            VerboseErrorMessage = $ErrorObject.Exception.Message
            AuditErrorMessage   = $ErrorObject.Exception.Message
        }
        if (-not [string]::IsNullOrEmpty($ErrorObject.ErrorDetails.Message)) {
            $httpErrorObj.VerboseErrorMessage = $ErrorObject.ErrorDetails.Message
        }
        elseif ($ErrorObject.Exception.GetType().FullName -eq 'System.Net.WebException') {
            if ($null -ne $ErrorObject.Exception.Response) {
                $streamReaderResponse = [System.IO.StreamReader]::new($ErrorObject.Exception.Response.GetResponseStream()).ReadToEnd()
                if (-not [string]::IsNullOrEmpty($streamReaderResponse)) {
                    $httpErrorObj.VerboseErrorMessage = $streamReaderResponse
                }
            }
        }
        try {
            $errorDetailsObject = ($httpErrorObj.VerboseErrorMessage | ConvertFrom-Json)
            # Make sure to inspect the error result object and add only the error message as a FriendlyMessage.
            $httpErrorObj.VerboseErrorMessage = $errorDetailsObject.error
            $httpErrorObj.AuditErrorMessage = $errorDetailsObject.error.message
            if ($null -eq $httpErrorObj.AuditErrorMessage) {
                $httpErrorObj.AuditErrorMessage = $errorDetailsObject.error
            }
        }
        catch {
            $httpErrorObj.AuditErrorMessage = $httpErrorObj.VerboseErrorMessage
        }
        Write-Output $httpErrorObj
    }
}

function Get-MSEntraAccessToken {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        $Certificate
    )
    try {
        # Get the DER encoded bytes of the certificate
        $derBytes = $Certificate.RawData

        # Compute the SHA-256 hash of the DER encoded bytes
        $sha256 = [System.Security.Cryptography.SHA256]::Create()
        $hashBytes = $sha256.ComputeHash($derBytes)
        $base64Thumbprint = [System.Convert]::ToBase64String($hashBytes).Replace('+', '-').Replace('/', '_').Replace('=', '')

        # Create a JWT (JSON Web Token) header
        $header = @{
            'alg'      = 'RS256'
            'typ'      = 'JWT'
            'x5t#S256' = $base64Thumbprint
        } | ConvertTo-Json
        $base64Header = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($header))

        # Calculate the Unix timestamp (seconds since 1970-01-01T00:00:00Z) for 'exp', 'nbf' and 'iat'
        $currentUnixTimestamp = [math]::Round(((Get-Date).ToUniversalTime() - ([datetime]'1970-01-01T00:00:00Z').ToUniversalTime()).TotalSeconds)

        # Create a JWT payload
        $payload = [Ordered]@{
            'iss' = "$entraidappid"
            'sub' = "$entraidappid"
            'aud' = "https://login.microsoftonline.com/$EntraIdTenantId/oauth2/token"
            'exp' = ($currentUnixTimestamp + 3600) # Expires in 1 hour
            'nbf' = ($currentUnixTimestamp - 300) # Not before 5 minutes ago
            'iat' = $currentUnixTimestamp
            'jti' = [Guid]::NewGuid().ToString()
        } | ConvertTo-Json
        $base64Payload = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($payload)).Replace('+', '-').Replace('/', '_').Replace('=', '')

        # Extract the private key from the certificate
        $rsaPrivate = $Certificate.PrivateKey
        $rsa = [System.Security.Cryptography.RSACryptoServiceProvider]::new()
        $rsa.ImportParameters($rsaPrivate.ExportParameters($true))

        # Sign the JWT
        $signatureInput = "$base64Header.$base64Payload"
        $signature = $rsa.SignData([Text.Encoding]::UTF8.GetBytes($signatureInput), 'SHA256')
        $base64Signature = [System.Convert]::ToBase64String($signature).Replace('+', '-').Replace('/', '_').Replace('=', '')
	
        # Extract the private key from the certificate
        if (-not $Certificate.HasPrivateKey -or -not $Certificate.PrivateKey) {
            throw "The certificate does not have a private key."
        }

        # Create the JWT token
        $jwtToken = "$($base64Header).$($base64Payload).$($base64Signature)"

        $createEntraAccessTokenBody = @{
            grant_type            = 'client_credentials'
            client_id             = $entraidappid
            client_assertion_type = 'urn:ietf:params:oauth:client-assertion-type:jwt-bearer'
            client_assertion      = $jwtToken
            resource              = 'https://graph.microsoft.com'
        }

        $createEntraAccessTokenSplatParams = @{
            Uri         = "https://login.microsoftonline.com/$EntraIdTenantId/oauth2/token"
            Body        = $createEntraAccessTokenBody
            Method      = 'POST'
            ContentType = 'application/x-www-form-urlencoded'
            Verbose     = $false
            ErrorAction = 'Stop'
        }

        $createEntraAccessTokenResponse = Invoke-RestMethod @createEntraAccessTokenSplatParams
        Write-Output $createEntraAccessTokenResponse.access_token
    }
    catch {
        $PSCmdlet.ThrowTerminatingError($_)
    }
}

function Get-MSEntraCertificate {
    [CmdletBinding()]
    param()
    try {
        $rawCertificate = [system.convert]::FromBase64String($EntraIdCertificateBase64String)
        $certificate = [System.Security.Cryptography.X509Certificates.X509Certificate2]::new($rawCertificate, $EntraIdCertificatePassword, [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable)
        Write-Output $certificate
    }
    catch {
        $PSCmdlet.ThrowTerminatingError($_)
    }
}

#endregion Entra ID functions



#region EntraID
try {
    $account = [PSCustomObject]@{   
        mobilePhone    = $phoneMobile
        businessPhones = @($phoneFixed)
    }

    if ([string]::IsNullOrEmpty($account.mobilePhone)) {
        $account.mobilePhone = $null
    }
    if ([string]::IsNullOrEmpty($account.businessPhones)) {
        $account.businessPhones = @()
    }

    # Setup Connection with Entra/Exo
    Write-Verbose 'connecting to MS-Entra'
    $certificate = Get-MSEntraCertificate
    $entraToken = Get-MSEntraAccessToken -Certificate $certificate
    
    #Add the authorization header to the request
    $authorization = @{
        Authorization  = "Bearer $entraToken";
        'Content-Type' = "application/json";
        Accept         = "application/json";
    } 
 
    $baseUpdateUri = "https://graph.microsoft.com/"
    $updateUri = $baseUpdateUri + "v1.0/users/$($entraidGUID)"
    $body = $account | ConvertTo-Json -Depth 10
 
    $response = Invoke-RestMethod -Uri $updateUri -Method PATCH -Headers $authorization -Body $body -Verbose:$false
    
    Write-Information "Finished updating Entra ID user [$userPrincipalName] attributes [MobilePhone] from [$phoneMobileOld] to [$phoneMobile] and [BusinessPhones] from [$phoneFixedOld] to [$phoneFixed]"
    $Log = @{
        Action            = "UpdateAccount" # optional. ENUM (undefined = default) 
        System            = "Entra ID" # optional (free format text) 
        Message           = "Successfully updated Entra ID user [$userPrincipalName] attributes [MobilePhone] from [$phoneMobileOld] to [$phoneMobile] and [BusinessPhones] from [$phoneFixedOld] to [$phoneFixed]"
        IsError           = $false # optional. Elastic reporting purposes only. (default = $false. $true = Executed action returned an error) 
        TargetDisplayName = $displayname # optional (free format text) 
        TargetIdentifier  = $([string]$entraidGUID) # optional (free format text) 
    }
    #send result back  
    Write-Information -Tags "Audit" -MessageData $log    
}
catch {
    $ex = $PSItem
    $errorMessage = Get-ErrorMessage -ErrorObject $ex

    Write-Verbose "Error at Line [$($errorMessage.InvocationInfo.ScriptLineNumber)]: $($errorMessage.InvocationInfo.Line). Error: $($($errorMessage.VerboseErrorMessage))"
    Write-Error "Could not update attribute [phoneMobile] of AD user [$userPrincipalName] to [$phoneMobile]. Error: $($errorMessage.AuditErrorMessage)"
    $Log = @{
        Action            = "UpdateAccount" # optional. ENUM (undefined = default) 
        System            = "Entra ID" # optional (free format text) 
        Message           = "Failed to update Entra ID user [$userPrincipalName] attributes [MobilePhone] from [$phoneMobileOld] to [$phoneMobile] and [BusinessPhones] from [$phoneFixedOld] to [$phoneFixed]"
        IsError           = $true # optional. Elastic reporting purposes only. (default = $false. $true = Executed action returned an error) 
        TargetDisplayName = $displayname # optional (free format text) 
        TargetIdentifier  = $([string]$entraidGUID) # optional (free format text) 
    }
    #send result back  
    Write-Information -Tags "Audit" -MessageData $log      
}
#endregion EntraID

#region AFAS functions
function Resolve-AFASProfitError {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]
        $ErrorObject
    )
    process {
        $httpErrorObj = [PSCustomObject]@{
            ScriptLineNumber = $ErrorObject.InvocationInfo.ScriptLineNumber
            Line             = $ErrorObject.InvocationInfo.Line
            ErrorDetails     = $ErrorObject.Exception.Message
            FriendlyMessage  = $ErrorObject.Exception.Message
        }
        if (-not [string]::IsNullOrEmpty($ErrorObject.ErrorDetails.Message)) {
            $httpErrorObj.ErrorDetails = $ErrorObject.ErrorDetails.Message
        }
        elseif ($ErrorObject.Exception.GetType().FullName -eq 'System.Net.WebException') {
            if ($null -ne $ErrorObject.Exception.Response) {
                $streamReaderResponse = [System.IO.StreamReader]::new($ErrorObject.Exception.Response.GetResponseStream()).ReadToEnd()
                if (-not [string]::IsNullOrEmpty($streamReaderResponse)) {
                    $httpErrorObj.ErrorDetails = $streamReaderResponse
                }
            }
        }
        try {
            $errorDetailsObject = ($httpErrorObj.ErrorDetails | ConvertFrom-Json)
            if ($null -ne $errorDetailsObject.externalMessage) {
                $httpErrorObj.FriendlyMessage = $errorDetailsObject.externalMessage
            }
            else {
                $httpErrorObj.FriendlyMessage = $errorDetailsObject
            }
        }
        catch {
            $httpErrorObj.FriendlyMessage = "[$($httpErrorObj.ErrorDetails)]"
        }
        Write-Output $httpErrorObj
    }
}
#endregion AFAS functions

#region AFAS
if (-not([string]::IsNullOrEmpty($employeeID))) {
    $BaseUrl = $AFASBaseUrl
    $ClientId = $AFASClientId
    $ClientSecret = $AFASClientSecret
    $getConnector = "T4E_HelloID_Target_Employees"
    $updateConnector = "KnEmployee"

    try {
        #Change mapping here
        # The field ids of the GetConnector are equal to the AFAS field codes, so each field is compared with the GetConnector field with the same name.
        # An empty value clears the field in AFAS. AFAS clears text fields with an empty string, not with JSON null.
        $afasFields = [ordered]@{
            # Telefoonnr. werk
            # 'TeNr' = [string]$phoneFixed
            # Mobiel werk
            'MbNr' = [string]$phoneMobile
        }

        $actionMessage = "validating AFAS employee number [$employeeID]"
        if ($employeeID -match '[,;]') {
            throw "Employee number [$employeeID] contains a comma or semicolon, which cannot be used in AFAS filter values"
        }

        $actionMessage = "retrieving AFAS OAuth access token"
        $splatTokenParams = @{
            Uri             = "$BaseUrl/oauth/token"
            Method          = 'POST'
            Body            = @{
                grant_type    = 'client_credentials'
                client_id     = $ClientId
                client_secret = $ClientSecret
            }
            ContentType     = 'application/x-www-form-urlencoded'
            UseBasicParsing = $true
            ErrorAction     = 'Stop'
            Verbose         = $false
        }
        $tokenResponse = Invoke-RestMethod @splatTokenParams

        if ([String]::IsNullOrWhiteSpace([String]$tokenResponse.access_token)) {
            throw 'OAuth token endpoint did not return an access_token.'
        }
        if ([String]::IsNullOrWhiteSpace([String]$tokenResponse.token_type) -or ([String]$tokenResponse.token_type).ToLowerInvariant() -ne 'bearer') {
            throw "OAuth token endpoint returned an unexpected token_type [$($tokenResponse.token_type)]. Expected [Bearer]."
        }

        $headers = @{
            Authorization = "$($tokenResponse.token_type) $($tokenResponse.access_token)"
            IntegrationId = '45963_140664' # Fixed value - Tools4ever Partner Integration ID
        }

        $actionMessage = "querying AFAS employee [$employeeID]"
        Write-Information "Querying AFAS employee with EmId [$employeeID]"
        $splatQueryParams = @{
            Uri             = "$BaseUrl/connectors/$($getConnector)?filterfieldids=EmId&filtervalues=$([uri]::EscapeDataString($employeeID))&operatortypes=1"
            Headers         = $headers
            Method          = 'GET'
            ContentType     = 'application/json;charset=utf-8'
            UseBasicParsing = $true
            ErrorAction     = 'Stop'
            Verbose         = $false
        }
        $currentAccount = @((Invoke-RestMethod @splatQueryParams).rows)

        if ($currentAccount.Count -eq 0) {
            throw "No AFAS employee found with EmId [$employeeID]. The employee may not exist or is out of scope of GetConnector [$getConnector]"
        }
        elseif ($currentAccount.Count -gt 1) {
            throw "Multiple AFAS employees found with EmId [$employeeID]. GetConnector [$getConnector] must return a single row per employee"
        }
        $currentAccount = $currentAccount[0]
        Write-Information "Found AFAS employee [$($currentAccount.EmId)]"

        if ([string]::IsNullOrWhiteSpace([string]$currentAccount.BcCo)) {
            throw "AFAS employee [$employeeID] is missing required person number [BcCo]. Verify the output of GetConnector [$getConnector]"
        }

        # Compare the mapped values with the current AFAS values. Only changed fields are sent. AFAS returns empty fields as null, which compares as an empty string.
        $propertiesChanged = [System.Collections.Generic.List[object]]::new()
        foreach ($fieldName in $afasFields.Keys) {
            $currentProperty = $currentAccount.PSObject.Properties[$fieldName]
            if ($null -eq $currentProperty) {
                throw "Field [$fieldName] is not available in GetConnector [$getConnector]. Add the field with the AFAS field code as field id"
            }
            if ([string]$currentProperty.Value -ne $afasFields[$fieldName]) {
                $propertiesChanged.Add([PSCustomObject]@{
                        Name     = $fieldName
                        OldValue = [string]$currentProperty.Value
                        Value    = $afasFields[$fieldName]
                    })
            }
        }

        if ($propertiesChanged.Count -gt 0) {
            $actionMessage = "updating AFAS employee [$employeeID]"
            Write-Information "Account property(s) required to update: [$($propertiesChanged.Name -join ',')]"

            $personFields = [ordered]@{
                # Zoek op BcCo (Persoons-ID)
                'MatchPer' = 0
                # Nummer
                'BcCo'     = $currentAccount.BcCo
            }
            foreach ($property in $propertiesChanged) {
                $personFields[$property.Name] = $property.Value
            }

            $updateAccount = [PSCustomObject]@{
                'AfasEmployee' = @{
                    'Element' = [ordered]@{
                        '@EmId'   = $currentAccount.EmId
                        'Objects' = @(
                            @{
                                'KnPerson' = @{
                                    'Element' = @{
                                        'Fields' = $personFields
                                    }
                                }
                            }
                        )
                    }
                }
            }

            $body = ($updateAccount | ConvertTo-Json -Depth 10)
            $splatUpdateParams = @{
                Uri             = "$BaseUrl/connectors/$updateConnector"
                Headers         = $headers
                Method          = 'PUT'
                Body            = ([System.Text.Encoding]::UTF8.GetBytes($body))
                ContentType     = 'application/json;charset=utf-8'
                UseBasicParsing = $true
                ErrorAction     = 'Stop'
                Verbose         = $false
            }
            $null = Invoke-RestMethod @splatUpdateParams

            $auditMessage = "Successfully updated AFAS employee [$employeeID] attributes $(($propertiesChanged | ForEach-Object { "[$($_.Name)] from [$($_.OldValue)] to [$($_.Value)]" }) -join ' and ')"
            Write-Information $auditMessage
            $Log = @{
                Action            = "UpdateAccount" # optional. ENUM (undefined = default)
                System            = "AFAS Employee" # optional (free format text)
                Message           = $auditMessage # required (free format text)
                IsError           = $false # optional. Elastic reporting purposes only. (default = $false. $true = Executed action returned an error)
                TargetDisplayName = $displayName # optional (free format text)
                TargetIdentifier  = $([string]$employeeID) # optional (free format text)
            }
            #send result back
            Write-Information -Tags "Audit" -MessageData $log
        }
        else {
            $auditMessage = "Successfully checked AFAS employee [$employeeID] attributes $(($afasFields.Keys | ForEach-Object { "[$_] [$($afasFields[$_])]" }) -join ' and '), no changes needed"
            Write-Information $auditMessage
            $Log = @{
                Action            = "UpdateAccount" # optional. ENUM (undefined = default)
                System            = "AFAS Employee" # optional (free format text)
                Message           = $auditMessage # required (free format text)
                IsError           = $false # optional. Elastic reporting purposes only. (default = $false. $true = Executed action returned an error)
                TargetDisplayName = $displayName # optional (free format text)
                TargetIdentifier  = $([string]$employeeID) # optional (free format text)
            }
            #send result back
            Write-Information -Tags "Audit" -MessageData $log
        }
    }
    catch {
        $ex = $PSItem
        if ($($ex.Exception.GetType().FullName -eq 'Microsoft.PowerShell.Commands.HttpResponseException') -or
            $($ex.Exception.GetType().FullName -eq 'System.Net.WebException')) {
            $errorObj = Resolve-AFASProfitError -ErrorObject $ex
            $warningMessage = "Error at Line '$($errorObj.ScriptLineNumber)': $($errorObj.Line). Error: $($errorObj.ErrorDetails)"
            $auditMessage = "Error $($actionMessage). Error: $($errorObj.FriendlyMessage)"
        }
        else {
            $warningMessage = "Error at Line '$($ex.InvocationInfo.ScriptLineNumber)': $($ex.InvocationInfo.Line). Error: $($ex.Exception.Message)"
            $auditMessage = "Error $($actionMessage). Error: $($ex.Exception.Message)"
        }
        $Log = @{
            Action            = "UpdateAccount" # optional. ENUM (undefined = default)
            System            = "AFAS Employee" # optional (free format text)
            Message           = $auditMessage # required (free format text)
            IsError           = $true # optional. Elastic reporting purposes only. (default = $false. $true = Executed action returned an error)
            TargetDisplayName = $displayName # optional (free format text)
            TargetIdentifier  = $([string]$employeeID) # optional (free format text)
        }
        #send result back
        Write-Information -Tags "Audit" -MessageData $log
        Write-Warning $warningMessage
        Write-Error $auditMessage
    }
}
else {
    Write-Information "Skipped update attribute [MbNr] and [TeNr] of AFAS employee [$displayName] to [$phoneMobile] and [$phoneFixed]: employeeID is empty"
    $Log = @{
        Action            = "UpdateAccount" # optional. ENUM (undefined = default)
        System            = "AFAS Employee" # optional (free format text)
        Message           = "Skipped update attribute [MbNr] and [TeNr] of AFAS employee [$displayName] to [$phoneMobile] and [$phoneFixed]: employeeID is empty" # required (free format text)
        IsError           = $false # optional. Elastic reporting purposes only. (default = $false. $true = Executed action returned an error)
        TargetDisplayName = $displayName # optional (free format text)
        TargetIdentifier  = $([string]$employeeID) # optional (free format text)
    }
    #send result back
    Write-Information -Tags "Audit" -MessageData $log
}
#endregion AFAS
