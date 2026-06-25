# Copyright (C) 2025 S&P Global.
#
# All Rights Reserved
#
# Notice: The information, data, processing technology, software (including source code),
# technical and intellectual concepts and processes and all other materials provided
# (collectively the "Property") are Copyright © 2025, S&P Global and/or its affiliates
# (together "S&P Global") and constitute the proprietary and confidential information of
# S&P Global. S&P Global reserves all rights in and to the Property. Any copying,
# reproduction, distribution, transmission or disclosure of the Property, in any form, is
# strictly prohibited without the prior written consent of S&P Global. Unless otherwise
# agreed in writing, the Property is provided on an "as is" basis and S&P Global makes no
# warranty, express or implied, as to its accuracy, completeness, timeliness, or to any
# results to be obtained by recipient nor shall S&P Global in any way be liable to any
# recipient for any inaccuracies, errors or omissions in the Property. Without limiting the
# generality of the foregoing, S&P Global shall have no liability whatsoever to any
# recipient of the Property, whether in contract, in tort (including negligence), under
# warranty, under statute or otherwise, in respect of any loss or damage suffered by any
# recipient as a result of or in connection with such Property, or any course of action
# determined, by it or any third party, whether or not based on the Property. The S&P Global
# logo is a registered trademark of S&P Global, and the trademarks of S&P Global used
# herein are protected by international laws. Any other names may be trademarks of their
# respective owners.

import os
import re
from collections.abc import Generator

import httpx
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest
from botocore.session import get_session

_REGION_PATTERN = re.compile(r"^[a-z]{2}(-gov)?-[a-z0-9-]+-\d+$")


def _infer_region_from_host(host: str) -> str | None:
    for part in host.split("."):
        if _REGION_PATTERN.match(part):
            return part
    return None


class SigV4HTTPXAuthz(httpx.Auth):
    def __init__(self, service: str = "bedrock-agentcore"):
        session = get_session()
        self.credentials = session.get_credentials()
        self.service = service
        self.region = (
            os.environ.get("AWS_REGION")
            or os.environ.get("AWS_DEFAULT_REGION")
            or session.get_config_variable("region")
        )
        assert self.region is not None, "SigV4HTTPXAuthz: AWS region must be provided or inferable"
        self.signer: SigV4Auth | None = None

    def _resolve_region(self, request: httpx.Request) -> str:
        if self.region:
            return self.region

        inferred_region = _infer_region_from_host(request.url.host or "")
        if inferred_region:
            self.region = inferred_region
            return inferred_region

        raise ValueError(
            "AWS region is required for SigV4 signing. Provide region, set "
            "AWS_REGION/AWS_DEFAULT_REGION, configure a default region, or use a "
            "regional endpoint."
        )

    def auth_flow(self, request: httpx.Request) -> Generator[httpx.Request, httpx.Response]:
        headers = dict(request.headers)
        headers.pop("connection", None)

        aws_request = AWSRequest(
            method=request.method,
            url=str(request.url),
            data=request.content,
            headers=headers,
        )

        region = self._resolve_region(request)
        self.signer = SigV4Auth(self.credentials, self.service, region)
        self.signer.add_auth(aws_request)

        request.headers.update(dict(aws_request.headers))
        request.headers.pop("connection", None)

        yield request
