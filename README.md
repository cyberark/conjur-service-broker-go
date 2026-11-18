# CyberArk Secrets Manager Service Broker for Cloud Foundry

The Secrets Manager Service Broker makes it easy to secure credentials used by applications in Cloud Foundry (CF) with CyberArk Secrets Manager. Using the Secrets Manager Service Broker, applications are given a Secrets Manager identity automatically when deployed, allowing them to securely retrieve secrets stored in Secrets Manager.

 This service broker supports both [CyberArk Secrets Manager, Self-Hosted](https://www.cyberark.com/products/secrets-manager-self-hosted/) and [Secrets Manager Open Source](https://www.conjur.org/). You need a Secrets Manager, Self-Hosted or Conjur OSS installation accessible by Cloud Foundry in order to use the Secrets Manager Service Broker.

The Secrets Manager Service Broker is an implementation of the [Open Service Broker API](https://www.openservicebrokerapi.org/) (version 2.15).

## Table of Contents

*   [Certification Level](#certification-level)
*   [Installation](#installation)
*   [Usage](#usage)
*   [Contributing](#contributing)
*   [License](#license)

Secrets Manager Service Broker is part of the CyberArk Secrets Manager
[Open Source Suite](https://cyberark.github.io/conjur/) of tools.

## Certification Level

![](https://img.shields.io/badge/Certification%20Level-Trusted-28A745?link=https://github.com/cyberark/community/blob/master/Conjur/conventions/certification-levels.md)

This repo is a **Trusted** level project. It is supported by CyberArk and has
been verified to work with Secrets Manager, Self-Hosted. For more detailed information on
our certification levels, see
[our community guidelines](https://github.com/cyberark/community/blob/master/Conjur/conventions/certification-levels.md#trusted).

## <a name="installation"> Installation Instructions

These instructions guide you through installing the Secrets Manager Service Broker
and the Secrets Manager Buildpack. The [Secrets Manager Buildpack](https://github.com/cyberark/cloudfoundry-conjur-buildpack)
is a supply buildpack that provides a lightweight binary based on [Summon](https://cyberark.github.io/summon/)
to Cloud Foundry applications. This allows secrets to be securely injected into your
application's environment at startup. Using the Secrets Manager Buildpack is a convenient way to
securely deliver the secrets that your application needs.

The Secrets Manager Buildpack and Secrets Manager Service Broker should be installed by an admin
Cloud Foundry user. Follow the instructions below to configure your CF installation
so that CF users in any org / space are able to see the
Secrets Manager service listing when they run `cf marketplace`. For more information on how
to use the Secrets Manager Service Broker when deploying applications, see the
[usage instructions](#service-broker-usage).

### Installing the Secrets Manager Service Broker

**IMPORTANT:** *Before you begin, ensure you are logged into your CF deployment via the CF CLI as an admin.*

1.  #### Target the org and space where you want the Service Broker application to run

    ```sh
    cf target -o cyberark-conjur -s conjur-service-broker
    ```

2.  #### Download and push the Service Broker application

    ```sh
    unzip conjur-service-broker-go.zip

    # Push the Service Broker app without binding a public route
    cf push --no-start --no-route
    ```

    > **NOTE:** For Service Broker versions pre-1.1.0, the release will not include a ZIP file. Instead of downloading
    > the release ZIP you can clone the repository itself.

    > **SECURITY NOTE:** `--no-route` prevents CF from binding the broker to an internet-reachable
    > shared domain. The Service Broker is a credential-minting endpoint whose only intended caller
    > is the CF Cloud Controller. Exposing it on a public route unnecessarily enlarges the attack
    > surface and enables brute-force attacks against the BasicAuth credentials. Always use an
    > internal route as described in the next step.

2a. #### Map an internal route and add a network policy

    Map the broker to CF's internal DNS domain so that only workloads inside the foundation
    can reach it, then grant the Cloud Controller explicit container-to-container access:

    ```sh
    # Map an internal route (the hostname is your choice; adjust to avoid collisions)
    cf map-route conjur-service-broker apps.internal --hostname conjur-service-broker

    # Allow the Cloud Controller to reach the broker on port 8080
    # Replace <cloud-controller-app> with the actual CC app name in your foundation
    cf add-network-policy <cloud-controller-app> conjur-service-broker \
        --port 8080 --protocol tcp
    ```

    The broker will now be reachable at `http://conjur-service-broker.apps.internal:8080`
    from within the foundation but not from the public internet.

    > **NOTE:** `apps.internal` is the default CF internal domain. Confirm the domain name
    > for your foundation by running `cf domains` and looking for a domain marked `internal`.

3.  #### Configure the Service Broker application

    The Secrets Manager Service Broker uses HTTP basic authentication, and the credentials it uses must be stored as environment variables in the Service Broker app:

    > **NOTE:** The username and password may be any values you choose. These are used by the Service Broker to verify
    > that requests are coming from the Cloud Foundry foundation.

    > **IMPORTANT:** `SECURITY_USER_NAME` and `SECURITY_USER_PASSWORD` are **required**. The broker will refuse to
    > start if either variable is empty or unset. Do not skip this step.

    ```sh
    cf set-env conjur-service-broker SECURITY_USER_NAME [value]
    cf set-env conjur-service-broker SECURITY_USER_PASSWORD [value]
    ```

    To configure the Service Broker to communicate with your external Secrets Manager instance, the Service Broker app requires the following environment variables:

    *   `CONJUR_ACCOUNT`:
        the account name for the Secrets Manager instance you are connecting to.

    *   `CONJUR_APPLIANCE_URL`:
        the URL of the Secrets Manager appliance instance you are connecting to. When using an HA Secrets Manager master cluster, this should be the URL of the master load balancer.

    *   `CONJUR_FOLLOWER_URL` (HA only):
        If using high availability, this should be the URL of a load balancer for the cluster's Follower instances. This is the URL that applications use to communicate with Secrets Manager.

    *   `CONJUR_POLICY`:
        the Policy branch where new Host identities should be added. The Secrets Manager identity specified in `CONJUR_AUTHN_LOGIN` must have `create` and `update` permissions on this policy branch.

        > **NOTE:** The `CONJUR_POLICY` is optional, but is *strongly* recommended. If this value is not specified, the Service Broker uses the `root` Secrets Manager policy.

        > **NOTE:** If you use multiple CloudFoundry foundations, this policy branch should include an identifier for the foundation to distinguish applications deployed in each foundation. For example, if you have both a `production` and `development` foundation, then your policy branches for each Secrets Manager Service Broker might be `cf/prod` and `cf/dev`.

    *   `CONJUR_AUTHN_LOGIN`:
        the identity of a Secrets Manager Host (of the form `host/host-id`) with `create`
        and `update` privileges on `CONJUR_POLICY`. This account is used to add
        and remove Hosts from Secrets Manager policy as apps are deployed to or removed
        from the platform.

        If you are using Secrets Manager, Self-Hosted, you should add an annotation on the
        Service Broker Host in policy to indicate which platform the Service
        Broker is used on. The policy you load should similar to:

        ```yaml
        - !host
          id: cf-service-broker
          annotations:
            platform: cloudfoundry
        ```

        You may elect to set `platform` to `cloudfoundry` or to `pivotalcloudfoundry`, for example. This annotation is used to set annotations on Hosts added by the Service Broker, so that they show in the Secrets Manager UI with the appropriate platform logo.

        > **NOTE:** The `CONJUR_AUTHN_LOGIN` value for the Host created in policy above is `host/cf-service-broker`.

    *   `CONJUR_AUTHN_API_KEY`:
        the API Key of the Secrets Manager Host whose identity you have provided in `CONJUR_AUTHN_LOGIN`.

    #### Certificate (mTLS) Authentication

    As an alternative to API key authentication, the service broker can authenticate to Secrets
    Manager using an X.509 client certificate (`authn-cert`). This requires the `authn-cert`
    authenticator to be configured in Secrets Manager beforehand (see the
    [authn-cert documentation](https://docs.cyberark.com/secrets-manager-sh/latest/en/content/operations/authn/authn-cert/authn-cert.htm)).

    When `CONJUR_AUTHN_CERT_SERVICE_ID` is set, certificate authentication is used and
    `CONJUR_AUTHN_LOGIN` / `CONJUR_AUTHN_API_KEY` are not required.

    *   `CONJUR_AUTHN_CERT_SERVICE_ID`:
        the authenticator service ID of the `authn-cert` authenticator configured in Secrets
        Manager (e.g. `acme-vm`). Setting this variable switches the service broker to
        certificate (mTLS) authentication mode.

    *   `CONJUR_CLIENT_CERT`:
        the PEM-encoded X.509 client certificate for mTLS authentication.
        Required when `CONJUR_AUTHN_CERT_SERVICE_ID` is set.

    *   `CONJUR_CLIENT_CERT_KEY`:
        the PEM-encoded private key for the client certificate.
        Required when `CONJUR_AUTHN_CERT_SERVICE_ID` is set.

    *   `CONJUR_AUTHN_CERT_HOST_ID`:
        the full Conjur host path of the service broker workload
        (e.g. `host/vm-workloads/cf-service-broker`). Required for `request` host-mode
        authenticators. Not required for `spiffe` host-mode authenticators — in that case
        the host identity is derived from the SPIFFE SAN URI in the client certificate.

    To load these environment variables into the Service Broker's environment, run:

    ```sh
    cf set-env conjur-service-broker CONJUR_AUTHN_CERT_SERVICE_ID [value]
    cf set-env conjur-service-broker CONJUR_CLIENT_CERT "$(cat client.crt)"
    cf set-env conjur-service-broker CONJUR_CLIENT_CERT_KEY "$(cat client.key)"
    cf set-env conjur-service-broker CONJUR_AUTHN_CERT_HOST_ID [value]  # optional for SPIFFE mode
    ```

    > **NOTE:** The Secrets Manager admin must perform the following steps before using cert auth:
    > 1. Create an `authn-cert` authenticator policy in `conjur/authn-cert/<service-id>`
    > 2. Set the `ca-cert` variable (the CA that signed `CONJUR_CLIENT_CERT`)
    > 3. Enable the authenticator: `conjur authenticator enable --id authn-cert/<service-id>`
    > 4. Create a host for the service broker with the required annotations and grant it to
    >    the `conjur/authn-cert/<service-id>/apps` group
    > 5. Grant the host `create` and `update` permissions on `CONJUR_POLICY`

    *   `CONJUR_SSL_CERTIFICATE`:
        the PEM-encoded x509 CA certificate chain for Secrets Manager. This is required if your Secrets Manager installation uses SSL (e.g. Secrets Manager, Self-Hosted).

        This value may be obtained by running the command:

        ```sh-session
        $ openssl s_client -showcerts -servername [CONJUR_DNS_NAME] \
            -connect [CONJUR_DNS_NAME]:443 < /dev/null 2> /dev/null \
            | sed -ne '/-BEGIN CERTIFICATE-/,/-END CERTIFICATE-/p'
        -----BEGIN CERTIFICATE-----
        ...
        -----END CERTIFICATE-----
        ```

    *   `CONJUR_FOLLOWER_SSL_CERTIFICATE` (HA only):
        If using high availability, this should be the SSL certificate chain of a load balancer for the cluster's Follower instances. It can be retrieved the same way as the `CONJUR_SSL_CERTIFICATE`. If not provided the value of `CONJUR_SSL_CERTIFICATE` will be used.

    *   `ENABLE_SPACE_IDENTITY`:
        When set to `true`, the service broker provides applications with a Space-level `host` identity, rather than create a new `host` identity for each application in Secrets Manager at bind time. This allows the broker to use a Secrets Manager follower for application binding, rather than the Secrets Manager master.

    To load these environment variables into the Service Broker's environment using **API key** authentication, run:

    ```sh
    cf set-env conjur-service-broker CONJUR_VERSION [value]
    cf set-env conjur-service-broker CONJUR_ACCOUNT [value]
    cf set-env conjur-service-broker CONJUR_APPLIANCE_URL [value]
    cf set-env conjur-service-broker CONJUR_AUTHN_LOGIN [value]
    cf set-env conjur-service-broker CONJUR_AUTHN_API_KEY [value]
    cf set-env conjur-service-broker CONJUR_POLICY [value]
    cf set-env conjur-service-broker CONJUR_SSL_CERTIFICATE [value]
    cf set-env conjur-service-broker ENABLE_SPACE_IDENTITY [value]
    ```

    Or using **certificate (mTLS)** authentication:

    ```sh
    cf set-env conjur-service-broker CONJUR_VERSION [value]
    cf set-env conjur-service-broker CONJUR_ACCOUNT [value]
    cf set-env conjur-service-broker CONJUR_APPLIANCE_URL [value]
    cf set-env conjur-service-broker CONJUR_AUTHN_CERT_SERVICE_ID [value]
    cf set-env conjur-service-broker CONJUR_CLIENT_CERT "$(cat client.crt)"
    cf set-env conjur-service-broker CONJUR_CLIENT_CERT_KEY "$(cat client.key)"
    cf set-env conjur-service-broker CONJUR_AUTHN_CERT_HOST_ID [value]
    cf set-env conjur-service-broker CONJUR_POLICY [value]
    cf set-env conjur-service-broker CONJUR_SSL_CERTIFICATE [value]
    cf set-env conjur-service-broker ENABLE_SPACE_IDENTITY [value]
    ```

4.  #### Start the Service Broker application

    ```sh
    cf start conjur-service-broker
    ```

    > **NOTE:** When the Service Broker application is started, it runs a health
    > check that validates its connection to your Secrets Manager instance.

5.  #### Register the Service Broker in Cloud Foundry

    Use the same Basic Auth credentials specified in your environment variables.
    Set `APP_URL` to the internal route you mapped in step 2a (adjust the hostname
    and port if you chose different values):

    ```sh
    APP_URL="http://conjur-service-broker.apps.internal:8080"
    cf create-service-broker conjur-service-broker "[username value]" "[password value]" "$APP_URL"
    ```

6.  #### List the Secrets Manager service in the marketplace for all Orgs and Spaces
    ```sh
    cf enable-service-access cyberark-conjur
    ```

The CyberArk Secrets Manager Service Broker is now installed and ready to use!

### Installing the Secrets Manager Buildpack

The Secrets Manager Buildpack uses a lightweight Go binary based on [Summon](https://cyberark.github.io/summon/) to load secrets into the environment of CF-deployed applications using the app's `secrets.yml` file.

For instructions on installing and using the Secrets Manager Buildpack, please [see the Secrets Manager Buildpack documentation](https://github.com/cyberark/cloudfoundry-conjur-buildpack).

## <a name="usage"> Using the Secrets Manager Service Broker

*   [Creating a Service Instance](#prepare-space)
*   [Connecting an Application to Secrets Manager](#connect-app)
*   [Rotating App Host Credentials](#rotate-credentials)

### <a name="prepare-space"> Creating a Secrets Manager Service Instance

1.  #### Confirm Secrets Manager Service is in the Marketplace

    Once the Service Broker is installed, you should see the service listing from any
    org / space:

    ```sh-session
    $ cf marketplace
    Getting services from marketplace in org cyberark-conjur-org / space cyberark-conjur-space as admin...
    OK

    service             plans                  description
    cyberark-conjur     community              An open source security service that provides secrets management, machine-identity based authorization, and more.

    TIP:  Use 'cf marketplace -s SERVICE' to view descriptions of individual plans of a given service.
    ```

2.  #### Create a Secrets Manager Service Instance

    When you are ready to use the Secrets Manager Service Broker, you can create a Secrets Manager
    service instance under the `community` plan in the org / space where you are
    deploying your application:

    ```sh
    cf create-service cyberark-conjur community conjur
    ```

    > **NOTE:** Service instances cannot be shared between spaces. A Secrets Manager
    > service instance must be created in each space where apps retrieve secrets
    > from Secrets Manager.

    ##### Organization and Space Groups

    For Elastic Application Runtime (EAR) for Tanzu Platform, VMware Tanzu
    Application Service (TAS), or Pivotal Cloud Foundry (PCF) 2.0+, when the
    service broker is provisioned in a space, it automatically
    creates policy branches and groups for the org and space. [See below](#permit-org-space)
    for more information on using these org and space groups to permit access to
    secrets in Secrets Manager.

    The policy the service broker loads to define these groups is similar to:

    ```yaml
    ---
    # Policy for the Organization
    - !policy
      # Organization GUID from the platform.
      # This may be obtained by running `cf org --guid {org name}
      id: cbd7a05a-b304-42a9-8f66-6827ae6f78a1
      annotations:
        pcf/orgName: my-organization # note that this is only added for Service Broker API 2.15 and up
        pcf/type: org
      body:
        # Group to privilege an entire organzation to a resource
        - !group

        # Policy for the Space
        - !policy
          # Space GUID from the platform.
          # This may be obtained by running `cf space --guid {space name}
          id: 8bf39f4a-ebde-437b-9c38-3d234b80631a
          annotations: #note that this only gets added on service broker api version 2.15 and up, when the attribute is made available to us.
            pcf/orgName: my-organization # note that this is only added for Service Broker API 2.15 and up
            pcf/spaceName: my-space
            pcf/type: space
          body:
            # Group to privilege an entire space to a resource
            # The service broker adds applications to this group automatically.
            - !group

        # Grant to add the Space group to the Org Group
        - !grant
          role: !group
          member: !group 8bf39f4a-ebde-437b-9c38-3d234b80631a
    ```

    ##### Application vs Space Host Identity

    When an application is bound to the Secrets Manager service, it receives an identity in Secrets Manager
    and credentials to authenticate to Secrets Manager.

    The service broker may be configured to either create a single Secrets Manager identity shared by
    all applications in a space, or to create a Secrets Manager identity for each application
    separately.

    In EAR, TAS, or PCF version 2.0+, when the service broker creates the identity for your application
    in Secrets Manager, it automatically adds it to a Secrets Manager Group representing the `Organization`
    and `Space` where the application is deployed. These groups may be used to control secret
    access at the org or space level, rather than the application host itself.

    ##### Space-scoped Identity

    Space-scoped identities are enabled by configuring the service broker with
    `ENABLE_SPACE_IDENTITY` set to `true`. This means that when a service instance is created
    in a space, the service broker creates a Secrets Manager Host for that space. When an application
    is bound to the service, the service broker gives it the credentials of the space identity,
    rather than create a new host identity for the application.

    The advantage to this is the bind operation only requires access to a Secrets Manager follower and
    not the Secrets Manager master. This promotes high-availability and scalability of app binding and secret
    retrieval.

    When using space host identities, only the org and space groups should be used for permitting
    access to secrets. More information on this is available [below.](#permit-org-space)

    ##### Application-scoped Identity

    When space identities are not enabled, the service broker creates a new Secrets Manager host identity
    for each application bound to the service. This requires that the service broker is able to
    communicate with the Secrets Manager master for each bind request.

    The advantage to this is finer-grained access control and audit logs in Secrets Manager.

    Application host identities may be permitted to access secrets at the [org and space level](#permit-org-space)
    or at the [application level.](#permit-app)

### <a name="connect-app"> Using Secrets Manager with a Cloud Foundry Application

1.  #### Create a `secrets.yml` File

    To leverage the Secrets Manager Buildpack so that secret values are automatically
    injected into your application's environment at runtime, your application needs
    a `secrets.yml` file is. The `secrets.yml` file gives a mapping of **environment variable name**
    to a **location where a secret is stored in Secrets Manager**. For more information about
    creating this file, [see the Summon documentation](https://cyberark.github.io/summon/#secrets.yml).

2.  #### Bind Your Application to the Secrets Manager Service

    Binding your application to the `secrets manager` service instance provides the application with an
    identity in Secrets Manager, and credentials that it may use to retrieve secrets.

    *   ##### Using the Cloud Foundry CLI

        To bind your application to the `secrets manager` service using the CLI, run the command:

        ```sh
        cf bind-service my-app conjur
        ```

    *   ##### Using the Application Manifest

        Alternatively you can specify the secrets manager service in your application manifest:
        ```yaml
        ---
        applications:
        - name: my-app
          services:
          - conjur
        ```

3.  #### Permit the Application to Access Secrets in Secrets Manager

    TAS applications can be granted access to secrets using either the Org and Space groups,
    or with the application host identity.

    ##### <a name="permit-org-space"> Privilege Org and Space Groups

    Applications can be granted access to secrets by privileging the Org or Space groups
    to read secrets using Secrets Manager policy.

    The group Ids use the Org and Space GUID identifiers, which may be obtained
    using the Cloud Foundry CLI:

    ```sh-session
    $ cf org --guid <org-name>
    6b40649e-331b-424d-afa0-6d569f016f51

    $ cf space --guid <space-name>
    72a928f6-bf7c-4732-a195-896f67bd1133
    ```

    For example, the policy to privilege a space group to access a secret is:

    ```yaml
    - !permit
      resource: my-secret-id
      role: !group cf/prod/6b40649e-331b-424d-afa0-6d569f016f51/72a928f6-bf7c-4732-a195-896f67bd1133
      privileges: [ read, execute ]
    ```

    ##### <a name="permit-app"> Privilege Application Host Identity

    > **NOTE:** Application Host identity permissions are not available when using Space Host Identies.

    After your application has been pushed to the platform, you can use its host identity in
    Secrets Manager policy to grant it access to secrets. The application does not have access to
    secrets and should not be started until this step is completed. To prevent the app from
    starting when it is first pushed, use the `--no-start` flag:

    ```sh
    cf push my-app --no-start
    ```

    The host identity of the application is stored in the `authn_login` field in the `cyberark-conjur`
    credentials in the application's environment, and might look something like
    `host/cf/prod/0299a19d-7de4-4e98-89f6-372ac7c0521f`.

    > **NOTE**: In EAR, TAS, or PCF version 2.0+, the host identity includes the
    > Organization and Space GUIDs in the Host identity, for example:

    `host/cf/prod/cbd7a05a-b304-42a9-8f66-6827ae6f78a1/8bf39f4a-ebde-437b-9c38-3d234b80631a/c363669e-e43b-40b9-b650-493d3bdb4663`

4.  #### Run Your Application

    > **NOTE**: If you use the Org and Space groups to permit access to secrets, and those
    > permissions are granted before pushing your application, this step is not required.
    > Your application will already have access to the secrets when it is initially pushed.

    Now that your application is privileged to access the secrets it needs in Secrets Manager,
    start or restage the app so that the Secrets Manager Buildpack can inject the secret values
    into the running application's environment.

    ```sh
    cf start my-app

    # or

    cf restage my-app
    ```

The secrets are now available to be used by the application, but are not visible
when you run `cf env my-app` or if you `cf ssh my-app` and run `printenv`.

### <a name="rotate-credentials"> Rotating Host API Keys

#### Rotating Application Host Identities

When using application host identities (`ENABLE_SPACE_IDENTITY=false`), the host API
key may be rotated by simply re-binding the application to the Secrets Manager service:

```sh
cf unbind-service <app-name> conjur
cf bind-service <app-name> conjur
```

> **NOTE:** This will issue a new identity to the application, not just a new API key,
> so any application specific permissions will need to be granted again. Any permissions
> granted to the org or space groups will be automatically inherited by the new identity.

#### Rotating Space Host Identities

Rotating the host API key when Space Host Identities are enabled (`ENABLE_SPACE_IDENTITY=true`)
requires coordinating the host credential update with all apps in a space.

1.  Rotate the Space Host API key using the Secrets Manager CLI. This will return the new API key for the host:

    ```sh
    conjur host rotate_api_key --host <cf policy root>/<org-guid>/<space-guid>

    # for example
    $ conjur host rotate_api_key --host cf/prod/6b40649e-331b-424d-afa0-6d569f016f51/72a928f6-bf7c-4732-a195-896f67bd1133
    1p9c5443sy1bg93ek2e062wsnmvy3p9k9j83nq841sj1sp2vasze1r
    ```

2.  Update the Space API key secret in Secrets Manager:
    ```sh
    conjur variable values add "<cf policy root>/<org-guid>/<space-guid>/space-host-api-key" "<api-key-value>"

    # For example:
    conjur variable values add "cf/prod/6b40649e-331b-424d-afa0-6d569f016f51/72a928f6-bf7c-4732-a195-896f67bd1133/space-host-api-key" "1p9c5443sy1bg93ek2e062wsnmvy3p9k9j83nq841sj1sp2vasze1r"
    ```

3.  Re-bind each application in the space to Secrets Manager

    > This will provide the updated credentials to each application

    ```sh
    cf unbind-service <app-name> conjur
    cf bind-service <app-name> conjur
    ```

4.  Re-stage each application in the space

    > This causes each app to retrieve its secrets using the rotated credentials

    ```sh
    cf restage <app-name>
    ```

#### <a name="examples"> Examples

##### Using the Secrets Manager Service Broker and Java API

The Secrets Manager Service Broker is most frequently used with the [Secrets Manager Buildpack](https://github.com/cyberark/cloudfoundry-conjur-buildpack), but you can also use the identity and authentication credentials provided by the service broker to authenticate with Secrets Manager using different tools. In this example we retrieve a secret value using the [Secrets Manager API for Java](https://github.com/cyberark/conjur-api-java).
Credentials are provided to the API via JSON stored in the `VCAP_SERVICES`
environment variable.

```java
package net.conjur.sample;

import java.io.StringReader;
import javax.json.Json;
import javax.json.JsonReader;
import javax.json.JsonObject;
import net.conjur.api.Endpoints;
import net.conjur.api.clients.ResourceClient;

public class App {
    public static void main(String[] args) {
        String vcapServices = System.getenv("VCAP_SERVICES");

        JsonReader jsonReader = Json.createReader(new StringReader(vcapServices));
        JsonObject credentials = jsonReader.readObject()
            .getJsonArray("cyberark-conjur")
            .getJsonObject(0)
            .getJsonObject("credentials");

        String account = credentials.getString("account");
        String apiKey = credentials.getString("authn_api_key");
        String applianceUrl = credentials.getString("appliance_url");
        String hostId = credentials.getString("authn_login");

        String authnUrl = String.format("%s/authn/%s", applianceUrl, account);
        String variableUrl = String.format("%s/secrets/%s/variable", applianceUrl, account);

        Endpoints conjurEndpoints = new Endpoints(authnUrl, variableUrl);
        ResourceClient conjurApi = new ResourceClient(hostId, apiKey, conjurEndpoints);

        String mySecretValue = conjurApi.retrieveSecret("dev/test-app/secret-key");

        System.out.println(mySecretValue);
    }
}
```

> **NOTE:** The  [`conjur-api-java`](https://github.com/cyberark/conjur-api-java) does not manage certificate trust. It is up
> to you to import the Secrets Manager CA certificate via `keytool` or otherwise.

> **NOTE:** `ResourceClient` should be used as the API client instead of `Conjur` (as in the example above). This differs slightly from what's
> documented in the [`cyberark/conjur-api-java`](https://github.com/cyberark/conjur-api-java) repository. The recommendation
> given here is different from the Java client library documentation because the Secrets Manager configuration is not stored in the
> standard `CONJUR_X` environment variables in this case.

## <a name="contributing"> Contributing

Information for developing and testing the service broker can be found in the
[Contributing Guide](CONTRIBUTING.md).

## <a name="license"> License

This repository is licensed under Apache License 2.0 - see [`LICENSE`](LICENSE) for more details.
